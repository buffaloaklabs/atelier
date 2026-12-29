#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Observation

    /// The Catalogs pane's state (decision 950): the installed plugins, and the install, run, tighten, setting and
    /// removal flows over the plugin store, the runner and the plugin secret store. It owns its own data directory and
    /// services, so the same object serves the Settings scene, which has no `StudioModel`, and the sheet a screenshot
    /// opens. Nothing here reaches the network, the Keychain or git except through `PluginServices`.
    @MainActor @Observable
    final class CatalogsModel {
        /// The install flow: the source the owner named, and where it is.
        struct InstallState: Equatable {
            enum Phase: Equatable {
                case preparing
                /// The summary the owner reads, and whether the manifest has errors that block accepting it.
                case asking(lines: [String], blocked: Bool)
                case failed(String)
            }

            var source: String
            var phase: Phase
        }

        /// The update flow (decision 1033): the plugin, and where its review is.
        struct UpdateState: Equatable {
            enum Phase: Equatable {
                case preparing
                /// The summary the owner reads, `PluginUpdateSummary`'s lines; whether the manifest has errors that block
                /// it; whether accepting deletes stored data or adds reach (a host, a tier, a program), which makes the
                /// button destructive; and the button's words.
                case asking(lines: [String], blocked: Bool, destructive: Bool, confirm: String)
                case applying
                /// What happened, in words: updated, or unchanged.
                case done([String])
                /// Why it was refused, in words: busy, a program plugin with no program host, a source that is gone.
                case failed(String)
            }

            var id: String
            var name: String
            var phase: Phase
        }

        let dataDirectory: URL
        private let services: PluginServices?
        private let now: @Sendable () -> Date
        private let sleep: @Sendable (Duration) async throws -> Void

        private(set) var rows: [PluginSummary] = []
        /// What went wrong the last time something was done, in words; cleared by the next action.
        var problem: String?
        /// The plugins running now.
        private(set) var running: Set<String> = []
        /// The last run's line, or its failure, by plugin ID.
        private(set) var runResults: [String: String] = [:]
        var install: InstallState?
        /// The plugin being updated, and where its review is (decision 1033).
        private(set) var update: UpdateState?
        /// The plugin whose removal waits for the owner's yes.
        private(set) var removal: PluginSummary?
        /// The plugin being removed now (decision 1592).
        private(set) var removing: String?
        /// What a removal deleted, said once after it.
        private(set) var removed: String?
        /// A tightening that would delete stored data, waiting for the owner's yes (decision 997).
        private(set) var tighteningQuestion: TighteningQuestion?

        /// Called after the plugins read again, so what shows a plugin's credit elsewhere can refresh (decision 958).
        @ObservationIgnored var onChange: (@MainActor () -> Void)?

        private var plan: PluginInstallPlan?
        /// The plan the owner is reading; handed over when it is applied, so an update still being applied never
        /// touches the next one's (decision 1979).
        private var updatePlan: PluginUpdatePlan?
        private var updateTask: Task<Void, Never>?
        private var task: Task<Void, Never>?
        private var runTasks: [String: Task<Void, Never>] = [:]
        private var removalTask: Task<Void, Never>?
        private var tighteningTask: Task<Void, Never>?
        private var reloadTask: Task<Void, Never>?
        private var reloadGeneration = 0
        /// Indexing is one chain: the index's lock keeps two writers from losing each other's products, and this keeps
        /// the pane's own from queueing behind each other on the lock off the main actor.
        private let indexer = IndexQueue()

        init(
            dataDirectory: URL, services: PluginServices?, now: @escaping @Sendable () -> Date = { Date() },
            sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
        ) {
            self.dataDirectory = dataDirectory
            self.services = services
            self.now = now
            self.sleep = sleep
            let store = PluginStore(dataDirectory: dataDirectory)
            // A staging folder an earlier launch left behind is swept once, off the main actor.
            Task.detached { store.sweepStaging(olderThan: 3_600) }
            reload()
        }

        private var store: PluginStore { PluginStore(dataDirectory: dataDirectory) }
        private var suggestions: SuggestionStore { SuggestionStore(dataDirectory: dataDirectory) }

        /// Whether a git address may be installed from here.
        var canInstallFromGit: Bool { services?.fetcher != nil }

        /// Reads the installed plugins again, off the main actor; a reading that is overtaken by a later one is dropped.
        func reload() {
            reloadGeneration += 1
            let generation = reloadGeneration
            let store = store
            let suggestions = suggestions
            let secrets = services?.secrets
            let at = now()
            reloadTask = Task { [weak self] in
                let read = await Task.detached { () -> Result<[PluginSummary], PluginInstallError> in
                    do throws(PluginInstallError) {
                        return .success(
                            try PluginSummary.read(store: store, suggestions: suggestions, secrets: secrets, now: at))
                    } catch {
                        return .failure(error)
                    }
                }.value
                guard let self, self.reloadGeneration == generation else { return }
                switch read {
                case .success(let rows): self.rows = rows
                case .failure(let error):
                    self.rows = []
                    self.problem = error.description
                }
                self.onChange?()
            }
        }

        /// Waits for the install preparation and every run, for tests and screenshots.
        func waitForIdle() async {
            await task?.value
            await updateTask?.value
            for run in Array(runTasks.values) { await run.value }
            await removalTask?.value
            await tighteningTask?.value
            // A reading overtaken by a later one is dropped, so wait until the newest has landed.
            while let current = reloadTask {
                await current.value
                if reloadTask == current { break }
            }
        }

        // MARK: Install

        /// Starts installing `text`, a folder or an https git address: stages it and reads its manifest. Nothing is
        /// installed until `confirmInstall`.
        func beginInstall(_ text: String) {
            problem = nil
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            cancelInstall()
            guard !trimmed.isEmpty else { return }
            let source: PluginInstallSource
            do throws(PluginInstallError) { source = try PluginInstallSource.parse(trimmed) } catch {
                install = InstallState(source: trimmed, phase: .failed(error.description))
                return
            }
            if case .git = source, services?.fetcher == nil {
                install = InstallState(
                    source: trimmed, phase: .failed("This build cannot fetch a git address; choose a folder."))
                return
            }
            install = InstallState(source: trimmed, phase: .preparing)
            let installer = PluginInstaller(
                store: store, fetcher: services?.fetcher ?? NoFetcher(), now: now, suggestionStore: suggestions,
                programs: services?.programs)
            task = Task { [weak self] in
                do throws(PluginInstallError) {
                    let prepared = try await installer.prepare(source)
                    guard let self, !Task.isCancelled, self.install?.source == trimmed else {
                        installer.discard(prepared)
                        return
                    }
                    self.plan = prepared
                    self.install?.phase = .asking(
                        lines: PluginInstallSummary.lines(prepared), blocked: prepared.hasErrors)
                } catch {
                    // The same staleness guard as the success path: a cancelled or replaced install shows nothing.
                    guard let self, !Task.isCancelled, self.install?.source == trimmed else { return }
                    self.install?.phase = .failed(error.description)
                }
            }
        }

        /// The owner's yes: commits the staged copy and records the acceptance of the plan they read.
        func confirmInstall() {
            guard let plan, case .asking(_, let blocked) = install?.phase, !blocked else { return }
            let installer = PluginInstaller(
                store: store, fetcher: services?.fetcher ?? NoFetcher(), now: now, suggestionStore: suggestions,
                programs: services?.programs)
            do throws(PluginInstallError) {
                _ = try installer.accept(plan)
                self.plan = nil
                install = nil
                problem = nil
            } catch {
                installer.discard(plan)
                self.plan = nil
                install?.phase = .failed(error.description)
            }
            reload()
        }

        /// The owner's no, or a closed sheet: the staged copy is removed.
        func cancelInstall() {
            task?.cancel()
            task = nil
            if let plan {
                PluginInstaller(
                    store: store, fetcher: services?.fetcher ?? NoFetcher(), now: now, suggestionStore: suggestions,
                    programs: services?.programs
                ).discard(plan)
            }
            plan = nil
            install = nil
        }

        // MARK: Update

        private var updater: PluginUpdater {
            PluginUpdater(
                store: store, fetcher: services?.fetcher ?? NoFetcher(), now: now, secrets: services?.secrets,
                suggestionStore: suggestions, programs: services?.programs)
        }

        /// Starts updating plugin `id` from the folder or git address it was installed from, as `atelier plugins update`
        /// does (decision 1033): off the main actor, the new copy is staged and checked and what changed is read into
        /// `PluginUpdateSummary`'s lines. Nothing changes until `confirmUpdate`. An update that changes nothing and
        /// deletes nothing finishes at once and says so; a run under way, or a program plugin while this build binds no
        /// program host (decision 976), is refused in words.
        func beginUpdate(_ id: String) {
            problem = nil
            cancelUpdate()
            guard let row = rows.first(where: { $0.id == id }) else { return }
            let name = row.name
            guard removing != id else { return }
            guard !running.contains(id) else {
                update = UpdateState(
                    id: id, name: name, phase: .failed("\(name) is running; update it when the run ends."))
                return
            }
            if row.tier == 2, services?.programs == nil {
                update = UpdateState(id: id, name: name, phase: .failed(Self.noProgramHostWords(name, id: id)))
                return
            }
            update = UpdateState(id: id, name: name, phase: .preparing)
            let updater = updater
            updateTask = Task { [weak self] in
                let prepared = await Task.detached { () -> Result<PluginUpdatePlan, PluginInstallError> in
                    do throws(PluginInstallError) { return .success(try await updater.prepare(id: id)) } catch {
                        return .failure(error)
                    }
                }.value
                guard let self, !Task.isCancelled, self.update?.id == id, self.update?.phase == .preparing else {
                    if case .success(let plan) = prepared { updater.discard(plan) }
                    return
                }
                switch prepared {
                case .failure(let error):
                    self.update?.phase = .failed(Self.refusalWords(error, name: name, id: id))
                case .success(let plan):
                    if plan.isUnchanged && plan.dataLoss.isEmpty {
                        // Nothing to read or accept: what an interrupted update left is finished, and it says so.
                        self.update?.phase = .applying
                        await self.apply(plan, id: id, name: name)
                        return
                    }
                    self.updatePlan = plan
                    let widens =
                        !plan.changes.hostsAdded.isEmpty || plan.reasons.contains(.tier)
                        || plan.reasons.contains(.program)
                    let confirm =
                        plan.isUnchanged
                        ? "Apply Terms and Delete"
                        : !plan.dataLoss.isEmpty ? "Delete and Update" : widens ? "Accept and Update" : "Update"
                    self.update?.phase = .asking(
                        lines: PluginUpdateSummary.lines(plan), blocked: plan.hasErrors,
                        destructive: !plan.dataLoss.isEmpty || widens, confirm: confirm)
                }
            }
        }

        /// `beginUpdate` once the plugins being read have landed, for a launch that opens Update… at once
        /// (`--catalogs-update`); `waitForIdle` waits for the review it starts.
        func beginUpdateAfterReading(_ id: String) {
            updateTask = Task { [weak self] in
                // A reading overtaken by a later one (the pane's own on appearing) lands nothing, so wait for the newest.
                while let current = self?.reloadTask {
                    await current.value
                    if self?.reloadTask == current { break }
                }
                guard let self else { return }
                self.beginUpdate(id)
                await self.updateTask?.value
            }
        }

        /// The owner's yes to the summary they read: the new copy swapped in, off the main actor.
        func confirmUpdate() {
            guard let plan = updatePlan, let state = update, case .asking(_, let blocked, _, _) = state.phase,
                !blocked
            else { return }
            updatePlan = nil
            update?.phase = .applying
            updateTask = Task { [weak self] in
                await self?.apply(plan, id: state.id, name: state.name)
            }
        }

        /// The owner's no, or a closed sheet: the staged copy is removed. An update already being applied runs to its end,
        /// since its swap cannot be stopped part way; the row says what it did.
        func cancelUpdate() {
            if update?.phase != .applying {
                updateTask?.cancel()
                updateTask = nil
                if let updatePlan { updater.discard(updatePlan) }
                updatePlan = nil
            }
            update = nil
        }

        /// Accepts `plan` off the main actor and says what happened, on the sheet and on the plugin's row.
        private func apply(_ plan: PluginUpdatePlan, id: String, name: String) async {
            let updater = updater
            let result = await Task.detached { () -> Result<PluginUpdateOutcome, PluginInstallError> in
                do throws(PluginInstallError) { return .success(try updater.accept(plan)) } catch {
                    updater.discard(plan)
                    return .failure(error)
                }
            }.value
            // The row keeps what happened even when the sheet was closed while the swap ran.
            let showing = update?.id == id
            switch result {
            case .success(let outcome):
                let lines = Self.outcomeWords(outcome, plan: plan, name: name)
                if showing { update?.phase = .done(lines) }
                runResults[id] = lines.joined(separator: " ")
            case .failure(let error):
                let why = Self.refusalWords(error, name: name, id: id)
                if showing { update?.phase = .failed(why) } else { runResults[id] = why }
            }
            reload()
        }

        /// What an accepted update did, in the CLI's words with what is left to enter in the pane.
        static func outcomeWords(_ outcome: PluginUpdateOutcome, plan: PluginUpdatePlan, name: String) -> [String] {
            var lines =
                plan.isUnchanged
                ? ["Nothing changed: \(name) \(outcome.installed.manifest.version) is as you accepted it."]
                : ["Updated \(name) to \(outcome.installed.manifest.version)."]
            lines += PluginUpdateSummary.outcomeLines(outcome)
            let toEnter =
                plan.changes.settingsAdded.filter(\.required).map(\.label)
                + plan.changes.settingsTurnedSecret + plan.changes.settingsTurnedPlain
            if !toEnter.isEmpty { lines.append("Enter \(toEnter.joined(separator: ", ")) under its settings.") }
            return lines
        }

        /// Why an update was refused, in the pane's words.
        static func refusalWords(_ error: PluginInstallError, name: String, id: String) -> String {
            switch error {
            case .busy:
                return "\(name) is running or being updated elsewhere; update it when that ends."
            case .sandboxUnavailable(let why):
                return "The new version of \(name) is a program plugin, and the sandbox it must run in is not "
                    + "available, so it is not updated: \(why)."
            default:
                return error.description
            }
        }

        /// A program plugin's update while the app binds no program host (decisions 976 and 1033).
        static func noProgramHostWords(_ name: String, id: String) -> String {
            "\(name) is a program plugin, and Drawing Room runs no program plugin yet, so it cannot be updated here. "
                + "`atelier plugins update \(id)` updates it."
        }

        // MARK: Run

        /// Fetches the plugin's feed under the host's policy and writes its catalog snapshot, off the main actor.
        func run(_ id: String) {
            guard !isBusy(id), removal?.id != id, update?.id != id else { return }
            guard let services else {
                runResults[id] = "This build cannot fetch a feed."
                return
            }
            problem = nil
            running.insert(id)
            runResults[id] = nil
            let runner = PluginRunner(
                store: suggestions, plugins: store, transport: services.transport, secrets: services.secrets, now: now,
                sleep: sleep, programs: services.programs, pacers: services.pacers)
            let suggestionStore = suggestions
            let clock = now
            let indexer = indexer
            runTasks[id] = Task { [weak self] in
                var line: String
                do throws(PluginRunError) {
                    let summary = try await runner.run(id)
                    line = PluginSummaryText.runLine(summary)
                    // A complete snapshot goes into the suggestion index with no model: nothing is judged, so the
                    // products rank with a neutral style term until `atelier suggestions index` judges them
                    // (decision 956).
                    if summary.complete {
                        line += await Self.indexLine(id, queue: indexer, store: suggestionStore, now: clock())
                    } else {
                        line += " The snapshot is incomplete, so it is not indexed."
                    }
                } catch {
                    if case .settingMissing(let key) = error {
                        line = "\(error.description) Enter it under Settings below, then run again (\(key))."
                    } else {
                        line = error.description
                    }
                }
                guard let self else { return }
                self.running.remove(id)
                self.runResults[id] = line
                self.runTasks[id] = nil
                self.reload()
            }
        }

        /// Indexes `id`'s newest catalog with no model, one at a time and off the main actor, and says what it did.
        private static func indexLine(_ id: String, queue: IndexQueue, store: SuggestionStore, now: Date) async
            -> String
        {
            switch await queue.index(id, store: store, now: now) {
            case .success(let indexed):
                if let why = indexed.skipped { return " Not indexed: \(why)." }
                return " Its products are in Suggest… now, not yet judged for style; "
                    + "`atelier suggestions index \(id)` judges them."
            case .failure(let error):
                return " It could not be indexed: \(error.description)"
            }
        }

        /// Serializes the pane's indexing: an actor runs one call at a time, and `index` never awaits.
        private actor IndexQueue {
            func index(_ id: String, store: SuggestionStore, now: Date) -> Result<
                CatalogIndexResult, SuggestionStoreError
            > {
                do throws(SuggestionStoreError) {
                    return .success(
                        try CatalogIndexer.index(
                            id, store: store, registry: SourceRegistry.loadInstalled(store: store), now: now))
                } catch {
                    return .failure(error)
                }
            }
        }

        // MARK: Tighten and settings

        /// A tightening that would delete stored data, waiting for the owner's yes (decision 997).
        struct TighteningQuestion: Equatable {
            var id: String
            var name: String
            var tightenings: TermsTightenings
            /// The tightenings recorded when the question was asked; confirming refuses if they changed (decision 1005).
            var base: TermsTightenings
            /// What it deletes, with the counts.
            var words: String
        }

        /// Applies the owner's tightening to `id`'s terms, which only ever become stricter. Off the main actor it first
        /// counts what the tightening would delete from stored data; when that is anything, it asks
        /// (`tighteningQuestion`) and records nothing until `confirmTighten` (decision 997).
        func tighten(_ id: String, _ request: TermsTightening.Request) {
            problem = nil
            guard let row = rows.first(where: { $0.id == id }) else { return }
            let tightened: TermsTightenings
            do {
                tightened = try TermsTightening.apply(request, to: row.tightenings, manifest: row.manifestTerms)
            } catch {
                problem = error.description
                return
            }
            guard tightened != row.tightenings else { return }
            let suggestions = suggestions
            let name = row.name
            let base = row.tightenings
            tighteningTask = Task { [weak self] in
                let loss = await Task.detached {
                    TermsTightening.preview(tightened, for: id, suggestions: suggestions)
                }.value
                guard let self, !Task.isCancelled else { return }
                if let words = loss.words {
                    self.tighteningQuestion = TighteningQuestion(
                        id: id, name: name, tightenings: tightened, base: base, words: words)
                } else {
                    await self.record(tightened, for: id, expecting: base)
                }
            }
        }

        /// Records the tightening the owner was asked about, deleting what it said.
        func confirmTighten() {
            guard let question = tighteningQuestion else { return }
            tighteningQuestion = nil
            tighteningTask = Task { [weak self] in
                await self?.record(question.tightenings, for: question.id, expecting: question.base)
            }
        }

        func cancelTighten() { tighteningQuestion = nil }

        /// Writes the tightening and applies it to stored data off the main actor, then says what went.
        private func record(_ tightenings: TermsTightenings, for id: String, expecting: TermsTightenings? = nil) async {
            let store = store
            let suggestions = suggestions
            let result = await Task.detached { () -> Result<StoredTermsEffect, PluginInstallError> in
                do throws(PluginInstallError) {
                    return .success(
                        try TermsTightening.record(
                            tightenings, for: id, plugins: store, suggestions: suggestions,
                            expecting: expecting))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let effect):
                // Data already stored follows the stricter terms at once, as the CLI's `tighten` (decision 992).
                let lines = TermsTightening.effectLines(effect)
                if !lines.isEmpty { runResults[id] = lines.joined(separator: " ") }
            case .failure(let error):
                problem = error.description
            }
            reload()
        }

        /// Saves a plain setting's value, or clears it when `value` is empty.
        func savePlain(_ id: String, key: String, value: String) {
            problem = nil
            do {
                if value.isEmpty {
                    try store.updateSettings { $0.values[id]?[key] = nil }
                } else {
                    let checked = try PluginSettingEntry.checkedPlain(value, key: key)
                    try store.updateSettings { $0.values[id, default: [:]][key] = checked }
                }
            } catch let error as PluginSettingsError {
                problem = error.description
            } catch let error as PluginInstallError {
                problem = error.description
            } catch {
                problem = "\(error)"
            }
            reload()
        }

        /// Saves a secret to the secret store and returns whether it was kept. The caller empties its field either
        /// way; the model keeps no copy.
        @discardableResult
        func saveSecret(_ id: String, key: String, value: String) -> Bool {
            problem = nil
            guard let secrets = services?.secrets else {
                problem = "This build has no place to keep a secret."
                return false
            }
            defer { reload() }
            do throws(PluginSecretError) {
                try secrets.save(value, plugin: id, key: key)
                return true
            } catch {
                problem = error.description
                return false
            }
        }

        func removeSecret(_ id: String, key: String) {
            problem = nil
            do throws(PluginSecretError) { try services?.secrets.remove(plugin: id, key: key) } catch {
                problem = error.description
            }
            reload()
        }

        // MARK: Remove

        func askRemove(_ id: String) {
            removed = nil
            // Not while it runs: a run's late write must not bring a removed plugin's catalog back.
            guard !running.contains(id) else {
                problem = "Wait for the run to finish before removing it."
                return
            }
            // One removal at a time, and the one under way is not asked about again.
            guard removing == nil else { return }
            removal = rows.first { $0.id == id }
        }

        func cancelRemove() { removal = nil }

        /// The owner's yes: deletes the plugin's products, photos, judgments, catalog files, secrets, settings, copy and
        /// acceptance; pieces imported from its suggestions keep their data. The work runs off the main actor, since it
        /// reads and rewrites the whole index and may wait for another writer's lock; the row reads "Removing…" and
        /// starts nothing until it ends (decision 1592).
        func confirmRemove() {
            guard let row = removal else { return }
            guard let secrets = services?.secrets else {
                removal = nil
                problem = "This build has no secret store, so it cannot remove a plugin's secrets; nothing was removed."
                return
            }
            removal = nil
            problem = nil
            removing = row.id
            let work = PluginRemoval(store: suggestions, plugins: store, secrets: secrets)
            let id = row.id
            removalTask = Task { [weak self] in
                let result = await Task.detached(priority: .userInitiated) {
                    () -> Result<SourcePurgeSummary, PluginRunError> in
                    do throws(PluginRunError) { return .success(try work.remove(id)) } catch { return .failure(error) }
                }.value
                guard let self else { return }
                switch result {
                case .success(let summary):
                    self.removed = "Removed \(row.name): \(summary.removalWords)."
                    self.runResults[id] = nil
                case .failure(let error):
                    self.problem = "\(error.description) Removing again finishes the job."
                }
                self.removing = nil
                self.removalTask = nil
                self.reload()
            }
        }

        /// Whether plugin `id` is busy, running or being removed, so its row starts nothing else.
        func isBusy(_ id: String) -> Bool { running.contains(id) || removing == id }

        /// What the removal dialog says: what goes and what stays.
        /// The tightening question's words (decision 997).
        static func tighteningWords(_ question: TighteningQuestion) -> String {
            let sentence = question.words.prefix(1).uppercased() + question.words.dropFirst()
            return "\(sentence). Clearing your changes later does not bring it back: the feed must be fetched and "
                + "the products judged again."
        }

        /// Beside Clear My Changes (decision 997).
        static let clearWords =
            "Terms only ever become stricter. Clearing your changes does not bring back data a tightening deleted."

        static func removalWords(_ row: PluginSummary) -> String {
            "Remove \(row.name) and delete its products, photos, catalog files, secrets and settings? Pieces you "
                + "imported from its suggestions keep their data."
        }

        /// The fetcher of a build with no git: refuses every address.
        private struct NoFetcher: PluginSourceFetching {
            func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult {
                throw .checkoutFailed("this build cannot fetch a git address")
            }
        }
    }
#endif
