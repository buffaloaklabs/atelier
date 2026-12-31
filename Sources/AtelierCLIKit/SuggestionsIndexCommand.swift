import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation
import FoundationModels

extension SuggestionsCommand {
    /// The judge's prompt version the index judges under unless told otherwise: version 2, the stricter typical
    /// (decisions 855 and 869).
    static let defaultPromptVersion = 2

    /// The profiles the index judges against: the bake-off's vocabulary, the playbook's with the owner's override and
    /// personal profile. Exit 2 when the playbook does not load.
    static func profiles(console: Console) throws -> [DesignProfile] {
        try Bakeoff.profiles(console: console)
    }

    /// Counts in the ledger the calls of any pass that ended before its summary, a crash, and marks them counted.
    /// Each is held while it is counted, so of passes started together one counts it (decision 1480).
    static func summarizeCrashedPasses(_ store: SuggestionStore, ledger: BudgetLedger, console: Console) async throws {
        for log in SuggestionPassLog.unsummarized(in: store) {
            guard let hold = try? log.hold() else { continue }
            defer { hold.release() }
            // Another pass may have counted it between the listing and the hold.
            guard let info = try log.info(), !info.summarized else { continue }
            try await summarize(
                log, ledger: ledger, note: "suggestions index \(log.folder.lastPathComponent), counted late")
            console.output("Counted \(log.folder.lastPathComponent)'s calls, left uncounted when it stopped.")
        }
    }

    /// Adds one ledger entry per model for `log`'s calls, then marks the pass summarized.
    static func summarize(_ log: SuggestionPassLog, ledger: BudgetLedger, note: String) async throws {
        for count in try log.callCounts() where count.calls > 0 {
            let billing = (try? CommandEnvironment.current.descriptor(count.model).billing) ?? .privateCloudCompute
            // A model that bills nothing, the stand-in, made no real call: the ledger has no entry for it (decision 934).
            if billing == .none { continue }
            try await ledger.recordPass(
                model: count.model, billing: billing, calls: count.calls, failed: count.failed, note: note)
        }
        try log.markSummarized()
    }

    /// The fallback kind models in the order asked: those `named`, else the judge's model then
    /// `ModelFallbacks.otherVendor`; a stand-in judge's default chain is the stand-in alone, so a stand-in pass
    /// reaches no real model. A model is listed once, and the kind model, which has just refused, never.
    static func kindFallbackChain(named: [String], judge: String, kindModel: String) -> [String] {
        let wanted =
            !named.isEmpty
            ? named : judge == SuggestionJudgmentLine.standInModel ? [judge] : [judge, ModelFallbacks.otherVendor]
        var chain: [String] = []
        for name in wanted where name != kindModel && !chain.contains(name) { chain.append(name) }
        return chain
    }

    /// `atelier suggestions index`.
    public struct Index: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            commandName: "index",
            abstract: "Build or update the suggestion index from a source's feed, resumably.",
            discussion: """
                Reads the newest .csv the owner put under suggestions/sources/<source>/ in the data directory (or \
                --feed), normalizes it into suggestions/products.json, asks the kind model for each product whose \
                category the source's table does not map, and judges each piece of furniture's style once with \
                --model, downloading its photo first, one at a time. A product the kind model refuses is asked of \
                each --kind-fallback-model in turn (by default the judge's model, then claude-code:claude-sonnet-5-6; \
                --no-kind-fallback asks none), and when the last refuses too, its kind is read from whole words of \
                its name and category, or left unmapped. When the judge reaches its usage limit (Private Cloud \
                Compute's daily quota), the rest of the pass is judged by each --judge-fallback-model in turn (by \
                default claude-code:claude-sonnet-5-6; --no-judge-fallback asks none), and a product a judge refuses \
                is asked of the next; a judgment by any of them counts as current. Reads the made-up feed and any catalog (.catalog.jsonl) installed under its own source folder. Each \
                call is a line in suggestions/passes/<date>-<source>/calls.jsonl; the ledger gets one entry per \
                model per pass. A throttle waits 60 s, doubling to 960 s, and the third in a row at 960 s stops the \
                pass; run it again to resume. pcc runs only through the signed CLI (`just suggestions …`). Exit 0 \
                when it ends, finished or at --limit; 3 when throttled; 130 when interrupted, by you or because its \
                source was removed or its terms became stricter meanwhile; 2 on a usage error.
                """
        )

        @Argument(help: "The source: made-up, or a catalog's source ID.")
        var source: String

        @Option(help: "The feed file to read, in place of the newest under suggestions/sources/<source>/.")
        var feed: String?

        @Option(help: "Stop after this many calls.")
        var limit: Int?

        @Option(help: "The style judge's model.")
        var model: String = "pcc"

        @Option(help: "The model that proposes a kind for an unmapped category.")
        var kindModel: String = "on-device"

        @Flag(help: "Ask no model for kinds: an unmapped product stays unmapped.")
        var noKindModel = false

        @Option(
            help: ArgumentHelp(
                "A model asked about a product the kind models before it refused; repeat it for a chain, asked in "
                    + "order. By default the judge's model (--model), then \(ModelFallbacks.otherVendor).",
                valueName: "name"))
        var kindFallbackModel: [String] = []

        @Flag(help: "Ask no fallback model when the kind model refuses: the keyword table reads the product at once.")
        var noKindFallback = false

        @Option(
            help: ArgumentHelp(
                "A judge asked once the judges before it reach their usage limit, or about a product they refused; "
                    + "repeat it for a chain, asked in order. By default \(ModelFallbacks.otherVendor).",
                valueName: "name"))
        var judgeFallbackModel: [String] = []

        @Flag(
            help:
                "Ask no fallback judge: when the judge reaches its usage limit, the pass backs off and ends throttled.")
        var noJudgeFallback = false

        @Flag(help: "Judge again each product judged on its text alone, when its photo downloads now.")
        var retryPhotos = false

        @Option(help: ArgumentHelp("The judge's prompt version: 1 or 2.", valueName: "version"))
        var promptVersion: Int = SuggestionsCommand.defaultPromptVersion

        public init() {}

        public func run() async throws {
            try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            let registry = SourceRegistry.loadInstalled(store: SuggestionsCommand.store)
            guard let reader = registry.source(id: source) else {
                console.error(
                    "No reader for the source '\(source)'; the sources are "
                        + "\(registry.sources.map(\.id).joined(separator: ", ")).")
                throw ExitCode(2)
            }
            guard reader.terms.mayStoreProducts else {
                console.error("The source '\(source)'s terms do not allow keeping its products, so it is not indexed.")
                throw ExitCode(2)
            }
            guard limit.map({ $0 >= 1 }) ?? true else {
                throw ArgumentParser.ValidationError("--limit must be positive.")
            }
            guard StyleJudgePrompt.versions.contains(promptVersion) else {
                throw ArgumentParser.ValidationError(
                    "--prompt-version must be from \(StyleJudgePrompt.versions.lowerBound) to "
                        + "\(StyleJudgePrompt.versions.upperBound), not \(promptVersion).")
            }
            let store = SuggestionsCommand.store
            if let skipped = try? store.readJudgments().skippedLines {
                SuggestionsCommand.tellSkippedJudgments(skipped, console: console)
            }
            let feedFile = try feedURL(store: store, source: reader, console: console)
            let data: Data
            do {
                data = try Data(contentsOf: feedFile)
            } catch {
                console.error("The feed \(feedFile.path) could not be read: \(error.localizedDescription)")
                throw ExitCode(1)
            }
            let clock = SuggestionsCommand.clock
            var read = reader.read(data)
            var complete = true
            var stamp: SourceStamp?
            if reader is PluginSource {
                // A catalog file's header says whether it lists the whole catalog and how long its terms keep it.
                let catalog = CatalogReader.read(data, expectedSource: source)
                guard let header = catalog.header else {
                    console.error(
                        "The catalog \(feedFile.path) has no readable header: \(catalog.problems.first ?? "empty").")
                    throw ExitCode(1)
                }
                read = FeedReadResult(records: catalog.products.map(FeedRecord.init), problems: catalog.problems)
                complete = header.complete
                stamp = SourceStamp(
                    fetchedAt: header.fetchedAt ?? clock(), refreshDays: reader.terms.refreshDays,
                    termsVersion: header.termsVersion, itemFetchTimes: header.itemFetchTimes)
            }
            let environment = CommandEnvironment.current
            let profiles = try SuggestionsCommand.profiles(console: console)
            let judgeDescriptor = try environment.descriptor(model)
            let judge = StyleJudgeAdapter(
                model: try make(judgeDescriptor, console: console), modelName: judgeDescriptor.name,
                billing: judgeDescriptor.billing, profiles: profiles, promptVersion: promptVersion,
                classifyFailure: judgeDescriptor.classifyFailure)
            if noKindFallback, !kindFallbackModel.isEmpty {
                throw ArgumentParser.ValidationError("--kind-fallback-model and --no-kind-fallback contradict.")
            }
            if noJudgeFallback, !judgeFallbackModel.isEmpty {
                throw ArgumentParser.ValidationError("--judge-fallback-model and --no-judge-fallback contradict.")
            }
            // Every judge in the chain is resolved and made before any call, so an unavailable one is a usage error;
            // each judges under the same profiles and prompt version, so under the same prompt hash (decision 1180).
            var judgeFallbacks: [StyleJudgeAdapter] = []
            if !noJudgeFallback {
                for name in ModelFallbacks.chain(after: judgeDescriptor.name, named: judgeFallbackModel) {
                    let descriptor = try environment.descriptor(name)
                    judgeFallbacks.append(
                        StyleJudgeAdapter(
                            model: try make(descriptor, console: console), modelName: descriptor.name,
                            billing: descriptor.billing, profiles: profiles, promptVersion: promptVersion,
                            classifyFailure: descriptor.classifyFailure))
                }
            }
            var proposer: KindProposerAdapter?
            var fallbacks: [KindProposerAdapter] = []
            if !noKindModel {
                let descriptor = try environment.descriptor(kindModel)
                proposer = KindProposerAdapter(
                    model: try make(descriptor, console: console), modelName: descriptor.name,
                    billing: descriptor.billing)
                // Every model in the chain is resolved and made before any call, so an unavailable one is a usage
                // error. Each fallback's calls are logged under its own name, so the pass's ledger entry for that
                // model counts them (decision 1120).
                if !noKindFallback {
                    for name in SuggestionsCommand.kindFallbackChain(
                        named: kindFallbackModel, judge: judgeDescriptor.name, kindModel: descriptor.name)
                    {
                        let fallbackDescriptor = try environment.descriptor(name)
                        fallbacks.append(
                            KindProposerAdapter(
                                model: try make(fallbackDescriptor, console: console),
                                modelName: fallbackDescriptor.name, billing: fallbackDescriptor.billing))
                    }
                }
            }
            if judgeDescriptor.name == "stand-in" || (!noKindModel && kindModel == "stand-in")
                || fallbacks.contains(where: { $0.modelName == "stand-in" })
                || judgeFallbacks.contains(where: { $0.modelName == "stand-in" })
            {
                console.output(
                    "The stand-in model answers with made-up judgments and kinds, from the product's name alone. "
                        + "They are recorded under the model name stand-in; no real model is called.")
            }
            let ledger = try environment.ledger(cap: nil)
            try await SuggestionsCommand.summarizeCrashedPasses(store, ledger: ledger, console: console)
            // A plugin's photos are fetched under its manifest's policy, as its feed was: declared hosts, redirects
            // checked, the caps (decision 916). A catalog file placed by hand has no manifest and keeps the transport.
            var photoTransport = SuggestionsCommand.transport
            if reader.terms.automatedAccess == .none {
                // Terms that allow no automated access allow no photo download either: such products are judged from
                // their text alone (decision 1001).
                photoTransport = nil
                console.output(
                    "The source's terms allow no automated access, so no photo is fetched; its products are judged "
                        + "from their text.")
            } else if judgeDescriptor.name == "stand-in" {
                // The stand-in judges from the product's name alone, so a photo would be fetched for nothing: no
                // download for a stand-in pass (decision 1007). A real model's pass downloads them as before.
                photoTransport = nil
                console.output("The stand-in judge reads no photo, so none is fetched.")
            } else if photoTransport == nil {
                // Going on would judge every product from its text alone and say nothing of it.
                console.error("No network transport is available for photos (none on this platform, or none bound).")
                throw ExitCode(1)
            }
            if let base = photoTransport {
                do {
                    photoTransport =
                        try PluginStore(
                            dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables)
                        ).photoTransport(
                            for: source, base: base) ?? base
                } catch {
                    console.error("\(error.description) The source '\(source)' is not indexed.")
                    throw ExitCode(2)
                }
            }
            let log = try SuggestionPassLog.create(in: store, source: source, date: Date())
            // Held until its calls are in the ledger, so a pass started meanwhile does not count them too.
            let hold = try log.hold()
            defer { hold.release() }
            let pass = SuggestionIndexPass(
                store: store, source: reader, records: read.records, problems: read.problems,
                complete: complete, stamp: stamp, judge: judge, judgeFallbacks: judgeFallbacks, kindProposer: proposer,
                kindFallbacks: fallbacks,
                transport: photoTransport, retriesPhotos: retryPhotos, limit: limit,
                photoPause: SuggestionsCommand.photoPause,
                sleep: SuggestionsCommand.throttleSleep, now: clock)
            let summary = try await pass.run(log: log)
            try await SuggestionsCommand.summarize(
                log, ledger: ledger, note: "suggestions index \(log.folder.lastPathComponent)")
            if !read.problems.isEmpty {
                console.output("\(read.problems.count) rows of the feed did not read:")
                for problem in read.problems { console.output("  \(problem)") }
            }
            let failures = summary.failed.sorted { $0.key.rawValue < $1.key.rawValue }
                .map { "\($0.value) \($0.key.rawValue)" }.joined(separator: ", ")
            console.output(
                "\(log.folder.lastPathComponent): \(summary.products) products, \(summary.calls) calls, "
                    + "\(summary.judged) judged\(Self.judgedWords(summary, judge: judge.modelName)), "
                    + (summary.shared > 0 ? "\(summary.shared) sharing a photo's judgment, " : "")
                    + "\(summary.proposed) kinds proposed\(Self.proposedWords(summary)), "
                    + "\(failures.isEmpty ? "no failures" : failures); \(summary.remaining) left to judge. "
                    + "Status: \(summary.status.rawValue).")
            for entry in summary.topFailureMessages() {
                console.output("  \(entry.count) x \(entry.message)")
            }
            for model in summary.limitReached {
                console.output("\(model) reached its usage limit; the models after it in its chain were asked instead.")
            }
            if let withdrawn = summary.withdrawn { console.output(withdrawn) }
            if summary.photosFailed > 0 {
                console.output("\(summary.photosFailed) photos did not download; those products were judged on text.")
            }
            switch summary.status {
            case .finished, .stoppedAtLimit: return
            case .throttled: throw ExitCode(3)
            case .interrupted: throw ExitCode(130)
            }
        }

        /// " (n by <model>, …)" when a judge other than `judge` judged any product, else nothing (decision 1180).
        static func judgedWords(_ summary: SuggestionPassSummary, judge: String) -> String {
            guard summary.judgedBy.contains(where: { $0.key != judge && $0.value > 0 }) else { return "" }
            let parts = summary.judgedBy.filter { $0.value > 0 }
                .sorted { $0.key == judge ? true : $1.key == judge ? false : $0.key < $1.key }
                .map { "\($0.value) by \($0.key)" }
            return " (\(parts.joined(separator: ", ")))"
        }

        /// " (n by <model>, …, m by keywords)" when a fallback or the keywords gave a kind, else nothing.
        static func proposedWords(_ summary: SuggestionPassSummary) -> String {
            var parts: [String] = []
            for (model, count) in summary.proposedByFallback.sorted(by: { $0.key < $1.key }) where count > 0 {
                parts.append("\(count) by \(model)")
            }
            if summary.proposedByKeywords > 0 { parts.append("\(summary.proposedByKeywords) by keywords") }
            return parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        }

        private func feedURL(store: SuggestionStore, source: any SuggestionSource, console: Console) throws -> URL {
            if let feed { return URL(fileURLWithPath: feed) }
            let folder = store.sourceFolder(source.id)
            if source is PluginSource, let newest = SourceRegistry.newestCatalogFile(in: folder) { return newest }
            let files =
                ((try? FileManager.default.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [
                        .contentModificationDateKey
                    ])) ?? []).filter { source.fileExtensions.contains($0.pathExtension.lowercased()) }
            let newest = files.max { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                return (left ?? .distantPast, lhs.lastPathComponent) < (right ?? .distantPast, rhs.lastPathComponent)
            }
            guard let newest else {
                console.error(
                    "No feed (\(source.fileExtensions.map { "." + $0 }.joined(separator: ", "))) is under "
                        + "\(folder.path); put the source's feed file there, or name one with --feed.")
                throw ExitCode(2)
            }
            return newest
        }

        private func make(_ descriptor: ModelDescriptor, console: Console) throws -> any LanguageModel {
            do {
                return try descriptor.make()
            } catch {
                console.error("\(descriptor.name) could not be made: \(error)")
                throw ExitCode(2)
            }
        }
    }

    /// `atelier suggestions status`.
    public struct Status: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "status",
            abstract: "Describe the suggestion index: products by kind, sizes, judgments and the last pass.",
            discussion: "Reads suggestions/ in the data directory; makes no model call."
        )

        @Option(help: ArgumentHelp("The prompt version judgments are counted current under.", valueName: "version"))
        var promptVersion: Int = SuggestionsCommand.defaultPromptVersion

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let store = SuggestionsCommand.store
            let registry = SourceRegistry.loadInstalled(store: store)
            func registryProblems() {
                for problem in registry.problems { console.output("Source problem: \(problem)") }
            }
            guard store.hasIndex else {
                console.output(
                    "No suggestion index yet; run `atelier suggestions index <source>` (`just suggestions index "
                        + "made-up` for the made-up feed).")
                registryProblems()
                return
            }
            let products: [SuggestionProduct]
            let judgments: [String: SuggestionJudgmentLine]
            do {
                products = try store.products()
                let reading = try store.readJudgments()
                judgments = reading.latest
                SuggestionsCommand.tellSkippedJudgments(reading.skippedLines, console: console)
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let profiles = try SuggestionsCommand.profiles(console: console)
            let hash = StyleJudgePrompt.hash(profiles: profiles, version: promptVersion)
            let sources = Set(products.flatMap { $0.sources.map(\.source) }).sorted()
            console.output("Suggestion index: \(products.count) products from \(sources.joined(separator: ", ")).")
            let passes = SuggestionPassLog.all(in: store).compactMap { try? $0.info() }
            let unindexed = registry.sources.map(\.id).filter { !sources.contains($0) }.sorted()
            for id in sources + unindexed {
                guard let source = registry.source(id: id) else {
                    console.output("  Source \(id): no reader in this build.")
                    continue
                }
                var line = "  Source \(id): \(source.terms.words)"
                if let version = source.terms.termsVersion { line += "; terms version \(version)" }
                if !sources.contains(id) { line += "; not indexed yet" }
                if let last = passes.last(where: { $0.source == id }),
                    source.terms.isStale(lastRead: last.startedAt, now: Date())
                {
                    line += "; stale, last read \(ISO8601DateFormatter().string(from: last.startedAt))"
                }
                console.output(line + ".")
            }
            registryProblems()
            var byKind: [FurnitureKind: [SuggestionProduct]] = [:]
            for product in products { if let kind = product.kind { byKind[kind, default: []].append(product) } }
            for kind in FurnitureKind.allCases {
                guard let list = byKind[kind] else { continue }
                let sized = list.filter { $0.size?.isMatchable(as: kind) == true }.count
                let heldOut = list.filter { $0.size?.heldOut == true }.count
                let proposed = list.filter(\.kindProposed).count
                let byKeywords = list.filter { $0.kindProposedBy == .keywords }.count
                var parts = ["\(sized) sized", "\(list.count - sized - heldOut) size unknown"]
                if heldOut > 0 { parts.append("\(heldOut) held out") }
                if proposed > 0 { parts.append("\(proposed) kind proposed") }
                if byKeywords > 0 { parts.append("\(byKeywords) of them by keywords") }
                console.output("  \(kind.rawValue): \(list.count) (\(parts.joined(separator: ", ")))")
            }
            let furniture = products.filter { $0.kind != nil }
            let current = furniture.filter { judgments[$0.id]?.promptHash == hash }.count
            let stale = furniture.filter { judgments[$0.id] != nil && judgments[$0.id]?.promptHash != hash }.count
            console.output(
                "Judged under prompt version \(promptVersion): \(current) of \(furniture.count); \(stale) under "
                    + "another prompt or profile version; \(furniture.count - current - stale) not yet.")
            // The judgments kept without a verdict for the personal profile (decision 1594).
            let noPersonal = furniture.filter {
                guard let line = judgments[$0.id], line.promptHash == hash else { return false }
                return !line.unjudgedProfiles.isEmpty
            }.count
            if noPersonal > 0 {
                console.output("  Without a verdict for your personal profile: \(noPersonal).")
            }
            // Which model made each current judgment, a fallback judge's included (decision 1180).
            var currentByModel: [String: Int] = [:]
            for product in furniture {
                if let line = judgments[product.id], line.promptHash == hash {
                    currentByModel[line.model, default: 0] += 1
                }
            }
            if !currentByModel.isEmpty {
                let parts = currentByModel.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                    .map { "\($0.key) \($0.value)" }
                console.output("  Judged by model: \(parts.joined(separator: ", ")).")
            }
            let notFurniture = products.filter { $0.kindReading == .notFurniture }.count
            let unmapped = products.filter { $0.kindReading == .unmapped }.count
            console.output("Not furniture: \(notFurniture). Kind unmapped: \(unmapped).")
            let byKeywords = products.filter { $0.kindProposedBy == .keywords }.count
            if byKeywords > 0 {
                console.output(
                    "Kinds read from keywords after the kind models refused: \(byKeywords).")
            }
            console.output("Priced in US dollars: \(products.filter { $0.usdPrice != nil }.count).")
            if let last = SuggestionPassLog.all(in: store).last, let info = try? last.info() {
                let calls = ((try? last.callCounts()) ?? []).reduce(0) { $0 + $1.calls }
                console.output(
                    "Last pass: \(last.folder.lastPathComponent), \(info.status?.rawValue ?? "did not end"), "
                        + "\(calls) calls.")
                if let judgedBy = info.judgedBy, judgedBy.keys.contains(where: { $0 != info.judgeModel }) {
                    let parts = judgedBy.sorted { $0.key < $1.key }.map { "\($0.value) by \($0.key)" }
                    console.output("  Judged in it: \(parts.joined(separator: ", ")).")
                }
                for model in info.limitReached ?? [] {
                    console.output("  \(model) reached its usage limit in it; the next model in its chain went on.")
                }
                let messages = SuggestionPassLog.topMessages((try? last.failureMessages()) ?? [:], limit: 5)
                if !messages.isEmpty {
                    console.output("Failed calls in the last pass, by message:")
                    for entry in messages { console.output("  \(entry.count) x \(entry.message)") }
                }
            }
        }
    }
}
