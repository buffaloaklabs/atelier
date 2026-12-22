#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Observation
    import Synchronization

    /// Settings' Taste tab (decision 1250): what the taste log holds, the targets it points to, and the owner's answer to
    /// each. The personal profile changes only by `accept(_:)` and `remove(_:)`, and by a deletion that takes the
    /// accepted targets too.
    ///
    /// Everything is read and fitted off the main actor. Each action reads the files again and works on what they then
    /// hold, never on what the tab last showed, and actions run one after the other.
    @MainActor @Observable
    final class TasteModel {
        /// Whether the note on the designer's prompts has been shown, in the app's defaults.
        static let noticeKey = "TasteNoticeShown"

        private(set) var counts = TasteCounts(rated: 0, kept: 0, discarded: 0)
        /// `nil` before the first reading, and when the log cannot be read.
        private(set) var result: TasteFitResult?
        private(set) var accepted: [LearnedTargets.Target] = []
        /// From the scores logged with each rating: the tab scores nothing again, and `atelier taste agreement` does.
        private(set) var agreement: TasteAgreement?
        private(set) var skippedLines = 0
        /// Why the log could not be read, or what the last action did not do.
        private(set) var problem: String?
        /// Why the learned targets' file is not used, with the ways out; no target can be changed meanwhile.
        private(set) var learnedProblem: String?
        /// Each accepted target the playbook leaves out, with why and the ways out.
        private(set) var skippedTargets: [TendencyMeasure: String] = [:]
        /// The targets of the owner's hand-written profile, which win over accepted ones (decision 1240).
        private(set) var handWritten: [TendencyMeasure: Tendency] = [:]
        /// Whether the playbook loads, without which nothing tells whether a target is hand-written.
        private(set) var hasPlaybook = true
        /// Whether the note on the designer's prompts shows: the first time the tab has a proposal, until it closes.
        private(set) var showsNotice = false
        /// Whether an action is under way.
        private(set) var isActing = false

        /// The question before the history is deleted, while it shows.
        private(set) var asksToDelete = false
        var alsoRemovesTargets = false

        @ObservationIgnored private let store: (any TasteRecording)?
        @ObservationIgnored private let loadPlaybook: @Sendable () -> Result<Playbook, PlaybookError>?
        @ObservationIgnored private let onChange: () -> Void
        @ObservationIgnored private let settleWrites: @MainActor () async -> Void
        @ObservationIgnored private let inTasteTurn: @MainActor (@escaping @Sendable () async -> Void) async -> Void
        @ObservationIgnored private let onHistoryDeleted: () -> Void
        @ObservationIgnored private let defaults: UserDefaults?
        @ObservationIgnored private let now: @Sendable () -> Date
        @ObservationIgnored private var work: Task<Void, Never>?

        /// - Parameters:
        ///   - store: where the window records too; `nil` for a launch that keeps no taste history.
        ///   - loadPlaybook: reads the playbook with the learned targets as they are on disk, `nil` when none is found;
        ///     run off the main actor.
        ///   - onChange: called after the accepted targets changed, for the window to read its playbook again.
        ///   - settleWrites: returns once what the window is writing to `store` is written.
        ///   - inTasteTurn: runs a deletion in its turn among the window's writes to `store`, so none lands in the middle.
        ///   - onHistoryDeleted: called after a deletion, whole or in part, for the window to read its stars again.
        ///   - defaults: where `noticeKey` is kept; `nil` keeps nothing, and the note then shows every time.
        init(
            store: (any TasteRecording)?,
            loadPlaybook: @escaping @Sendable () -> Result<Playbook, PlaybookError>?,
            onChange: @escaping () -> Void, settleWrites: @escaping @MainActor () async -> Void = {},
            inTasteTurn: @escaping @MainActor (@escaping @Sendable () async -> Void) async -> Void = { await $0() },
            onHistoryDeleted: @escaping () -> Void = {}, defaults: UserDefaults? = nil,
            now: @escaping @Sendable () -> Date = { Date() }
        ) {
            self.store = store
            self.loadPlaybook = loadPlaybook
            self.onChange = onChange
            self.settleWrites = settleWrites
            self.inTasteTurn = inTasteTurn
            self.onHistoryDeleted = onHistoryDeleted
            self.defaults = defaults
            self.now = now
            if store == nil { problem = TasteText.noStore }
        }

        var keepsHistory: Bool { store != nil }
        /// Whether a proposal may be declined or an accepted target removed: the store refuses to write over a file it
        /// cannot read.
        var canChangeTargets: Bool { keepsHistory && !isActing && learnedProblem == nil }
        /// Whether a proposal may be accepted: also that the owner's own profile was read, since its target wins and the
        /// card says so first.
        var canAccept: Bool { canChangeTargets && hasPlaybook }

        /// Reads everything again.
        func refresh() async {
            guard let store else { return }
            await inTurn { [self] in
                await settleWrites()
                show(await read(store))
            }
        }

        func accept(_ measure: TendencyMeasure) async {
            guard canAccept else { return }
            await answer(measure, reloads: true) { $0.accepting($1, at: $2) }
        }

        func decline(_ measure: TendencyMeasure) async {
            guard canChangeTargets else { return }
            await answer(measure, reloads: false) { $0.declining($1, at: $2) }
        }

        func remove(_ measure: TendencyMeasure) async {
            guard let store, canChangeTargets else { return }
            let date = now()
            await act { [self] in
                let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                    do {
                        let learned = try store.learned()
                        let next = learned.removing(measure, at: date)
                        if next != learned { try store.writeLearned(next) }
                        return nil
                    } catch {
                        return String(describing: error)
                    }
                }.value
                show(await read(store), problem: failure)
                if failure == nil { onChange() }
            }
        }

        // MARK: Deleting the history

        func askToDelete() {
            guard keepsHistory, !isActing else { return }
            alsoRemovesTargets = false
            asksToDelete = true
        }

        func cancelDelete() { asksToDelete = false }

        /// Deletes the log and the ratings, and the accepted targets too when `includingLearned`. When it fails part of
        /// the way, `problem` says what is gone.
        func deleteHistory(includingLearned: Bool) async {
            guard let store, !isActing else { return }
            asksToDelete = false
            let date = now()
            await act { [self] in
                // What the window was still writing goes with the rest, and nothing it writes lands in the middle.
                let failure = DeletionFailure()
                await inTasteTurn {
                    await Task.detached(priority: .userInitiated) {
                        do {
                            try store.deleteHistory(includingLearned: includingLearned, at: date)
                        } catch {
                            let choices = try? store.events()
                            failure.text.withLock {
                                $0 = TasteText.deletionFailed(
                                    String(describing: error),
                                    choicesGone: choices.map { $0.events.isEmpty && $0.skipped == 0 } ?? false,
                                    ratingsGone: (try? store.ratings())?.ratings.isEmpty ?? false)
                            }
                        }
                    }.value
                }
                show(await read(store), problem: failure.text.withLock { $0 })
                onHistoryDeleted()
                if includingLearned { onChange() }
            }
        }

        /// Why a deletion failed, which its turn in the window's line of writes cannot return.
        private final class DeletionFailure: Sendable {
            let text = Mutex<String?>(nil)
        }

        /// The tab closed: the note has been seen.
        func closed() {
            showsNotice = false
            asksToDelete = false
        }

        // MARK: Taking turns

        /// Runs `body` after everything asked for before it.
        private func inTurn(_ body: @escaping @MainActor () async -> Void) async {
            let previous = work
            let task = Task {
                await previous?.value
                await body()
            }
            work = task
            await task.value
        }

        private func act(_ body: @escaping @MainActor () async -> Void) async {
            isActing = true
            await inTurn(body)
            isActing = false
        }

        private enum Answer: Sendable {
            case written
            case changed
            case failed(String)
        }

        /// Writes the owner's answer to the proposal shown for `measure`. The samples are fitted again first, and when
        /// they no longer give the proposal exactly as shown nothing is written and the new one is shown.
        private func answer(
            _ measure: TendencyMeasure, reloads: Bool,
            _ change: @escaping @Sendable (LearnedTargets, TasteProposal, Date) -> LearnedTargets
        ) async {
            guard let store, let shown = result?.proposals.first(where: { $0.measure == measure }) else { return }
            let date = now()
            let loadPlaybook = loadPlaybook
            await act { [self] in
                await settleWrites()
                let answer = await Task.detached(priority: .userInitiated) { () -> Answer in
                    let fresh = Reading(store: store, playbook: loadPlaybook())
                    guard let learned = fresh.learned,
                        fresh.result?.proposals.first(where: { $0.measure == measure }) == shown
                    else { return .changed }
                    do {
                        try store.writeLearned(change(learned, shown, date))
                        return .written
                    } catch {
                        return .failed(String(describing: error))
                    }
                }.value
                let reading = await read(store)
                switch answer {
                case .written:
                    show(reading)
                    if reloads { onChange() }
                case .changed: show(reading, problem: TasteText.proposalChanged)
                case .failed(let reason): show(reading, problem: reason)
                }
            }
        }

        // MARK: Reading

        /// What the files hold, and what follows from it.
        private struct Reading: Sendable {
            var counts = TasteCounts(rated: 0, kept: 0, discarded: 0)
            var result: TasteFitResult?
            var agreement: TasteAgreement?
            var skippedLines = 0
            var logProblem: String?
            /// `nil` when the file cannot be read.
            var learned: LearnedTargets?
            var learnedProblem: String?
            var skippedTargets: [TendencyMeasure: String] = [:]
            var handWritten: DesignProfile?
            /// Why the playbook or the owner's profile cannot be read; `nil` when it can.
            var playbookProblem: String?

            init(store: any TasteRecording, playbook loaded: Result<Playbook, PlaybookError>?) {
                let playbook = try? loaded?.get()
                switch loaded {
                case .success?: break
                case .failure(let error)?: playbookProblem = TasteText.playbookUnreadable(error.description)
                case nil: playbookProblem = TasteText.noPlaybook
                }
                handWritten = playbook?.handWrittenPersonal
                do {
                    learned = try store.learned()
                } catch {
                    learnedProblem = TasteText.learnedIgnored(String(describing: error))
                }
                for warning in playbook?.warnings ?? [] {
                    switch warning {
                    case .learnedTargetsIgnored(let path, let reason):
                        // The store's own words come first: they say when a newer build wrote the file.
                        if learnedProblem == nil {
                            learnedProblem = TasteText.learnedIgnored("\(path) is not used: \(reason)")
                        }
                    case .learnedTargetSkipped(let path, let measure, let reason):
                        skippedTargets[measure] = TasteText.skippedTarget(reason: reason, path: path)
                    case .profile, .ignoredFile: break
                    }
                }
                do {
                    let read = try store.events()
                    skippedLines = read.skipped
                    counts = TasteEvidence.counts(from: read.events)
                    agreement = TasteAgreement.measure(events: read.events) { _ in nil }
                    result = TasteFit.fit(
                        samples: TasteEvidence.samples(from: read.events),
                        handEdits: TasteEvidence.handEdits(from: read.events), handWritten: handWritten,
                        learned: learned)
                } catch {
                    logProblem = String(describing: error)
                }
            }
        }

        private func read(_ store: any TasteRecording) async -> Reading {
            let loadPlaybook = loadPlaybook
            return await Task.detached(priority: .userInitiated) {
                Reading(store: store, playbook: loadPlaybook())
            }.value
        }

        private func show(_ reading: Reading, problem actionProblem: String? = nil) {
            counts = reading.counts
            result = reading.result
            accepted = TendencyMeasure.allCases.compactMap { reading.learned?.target($0) }
            agreement = reading.agreement
            skippedLines = reading.skippedLines
            learnedProblem = reading.learnedProblem
            skippedTargets = reading.skippedTargets
            handWritten = Dictionary(
                (reading.handWritten?.tendencies ?? []).map { ($0.measure, $0) },
                uniquingKeysWith: { first, _ in first })
            hasPlaybook = reading.playbookProblem == nil
            let problems = [actionProblem, reading.logProblem, reading.playbookProblem].compactMap(\.self)
            problem = problems.isEmpty ? nil : problems.joined(separator: " ")
            showNoticeOnce()
        }

        private func showNoticeOnce() {
            guard !showsNotice, result?.proposals.isEmpty == false, defaults?.bool(forKey: Self.noticeKey) != true
            else { return }
            showsNotice = true
            defaults?.set(true, forKey: Self.noticeKey)
        }
    }
#endif
