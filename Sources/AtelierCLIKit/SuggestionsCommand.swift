import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation
import FoundationModels

#if os(macOS)
    import AtelierListing
#endif

/// `atelier suggestions`: suggesting real products for a room's items. `bakeoff` is Phase 0 (decisions 780 to 787);
/// `index` and `status` build and describe the suggestion index (decisions 867 to 869). `pcc` runs only through the
/// signed CLI, `just suggestions …`.
public struct SuggestionsCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "suggestions",
        abstract: "Suggest real products for a room's items, from an index built offline.",
        subcommands: [Index.self, Status.self, For.self, Plan.self, Bakeoff.self]
    )

    public init() {}

    /// What downloads products' photos while indexing: `URLSessionTransport` on macOS. Tests bind a
    /// `StandInTransport` (`everySuggestionsIndexTestBindsTheTransport`).
    @TaskLocal public static var transport: (any HTTPTransport)? = ListingCommand.liveTransport

    /// The pause between two photo downloads while indexing; tests bind zero.
    @TaskLocal public static var photoPause: Duration = .seconds(1)

    /// How the index pass waits after a throttle; tests bind one that returns at once, so a spent chain ends the pass
    /// throttled without the waits (decision 1180).
    @TaskLocal public static var throttleSleep: @Sendable (Duration) async throws -> Void = {
        try await Task.sleep(for: $0)
    }

    /// The time the commands take as now; tests bind a fixed one, and `nil` is the clock's.
    @TaskLocal public static var now: Date?

    /// The clock the commands read: the bound time, else the system's.
    static var clock: @Sendable () -> Date {
        guard let fixed = now else { return { Date() } }
        return { fixed }
    }

    /// Drops the expired products at the start of a command and says so on one line when it dropped anything
    /// (decision 913).
    static func purgeExpired(store: SuggestionStore, console: Console) throws {
        let summary: SourcePurgeSummary
        do {
            summary = try store.purgeExpired(now: clock(), registry: SourceRegistry.loadInstalled(store: store))
        } catch {
            console.error(error.description)
            throw ExitCode(1)
        }
        guard !summary.isEmpty else { return }
        console.output(summary.purgeWords)
    }

    /// Says on standard error which lines of `judgments.jsonl` were skipped as unreadable and why, when any were: their
    /// products are judged again (decisions 1350 and 1522).
    static func tellSkippedJudgments(_ skipped: [UnreadableLine], console: Console) {
        guard !skipped.isEmpty else { return }
        console.error(
            "Skipped \(skipped.count) unreadable \(skipped.count == 1 ? "line" : "lines") in judgments.jsonl: "
                + "\(places(of: skipped)).")
    }

    /// "lines 4 and 9 (not valid JSON); line 12 (no 'judgment')": at most ten numbers for each reason, the reasons in the
    /// order they first come.
    static func places(of lines: [UnreadableLine]) -> String {
        var reasons: [String] = []
        for line in lines where !reasons.contains(line.reason) { reasons.append(line.reason) }
        return reasons.map { reason in
            let numbers = lines.filter { $0.reason == reason }.map { String($0.number) }
            var shown = Array(numbers.prefix(10))
            if numbers.count > shown.count { shown.append("\(numbers.count - shown.count) more") }
            let list =
                shown.count == 1
                ? shown[0] : "\(shown.dropLast().joined(separator: ", ")) and \(shown[shown.count - 1])"
            return "\(numbers.count == 1 ? "line" : "lines") \(list) (\(reason))"
        }.joined(separator: "; ")
    }

    /// Parses `arguments` as a suggestions subcommand other than `bakeoff` and runs it, writing to `console`: the
    /// tests' way in.
    static func execute(_ arguments: [String], console: Console) async throws {
        let command = try parseAsRoot(arguments)
        switch command {
        case let index as Index: try await index.execute(console: console)
        case let status as Status: try status.execute(console: console)
        case let suggest as For: try suggest.execute(console: console)
        case let plan as Plan: try plan.execute(console: console)
        default: throw ArgumentParser.ValidationError("Name a suggestions command.")
        }
    }

    /// The suggestion index in the current environment's data directory.
    static var store: SuggestionStore {
        SuggestionStore(dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables))
    }

    /// `atelier suggestions bakeoff`.
    public struct Bakeoff: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "bakeoff",
            abstract: "Measure whether Apple's models can judge products' style, against ABO's labels and the owner's.",
            discussion: """
                Reads Amazon Berkeley Objects from the data directory's datasets/abo/ (listings CC BY 4.0, credited to \
                Amazon.com; the owner downloads them and abo-images-small) and writes everything under \
                suggestions/bakeoff/. Nothing from ABO reaches the studio or the catalog (decision 780).
                """,
            subcommands: [
                Count.self, Sample.self, TopUp.self, Page.self, ImportLabels.self, Prints.self, Judge.self, Report.self,
                Synthesize.self,
            ]
        )

        public init() {}

        /// Parses `arguments` as a bake-off subcommand and runs it, writing to `console`: the tests' way in.
        static func execute(_ arguments: [String], console: Console) async throws {
            let command = try parseAsRoot(arguments)
            switch command {
            case let count as Count: try count.execute(console: console)
            case let sample as Sample: try sample.execute(console: console)
            case let topUp as TopUp: try topUp.execute(console: console)
            case let page as Page: try page.execute(console: console)
            case let importLabels as ImportLabels: try importLabels.execute(console: console)
            case let judge as Judge: try await judge.execute(console: console)
            case let prints as Prints: try prints.execute(console: console)
            case let report as Report: try report.execute(console: console)
            case let synthesize as Synthesize: try synthesize.execute(console: console)
            default: throw ArgumentParser.ValidationError("Name a bake-off command.")
            }
        }

        /// The bake-off's folder in the current environment's data directory.
        static var folder: BakeoffFolder {
            BakeoffFolder(dataDirectory: DataDirectory.url(environment: CommandEnvironment.current.variables))
        }

        /// Every `amazon.com` listing in the ABO folder; exit 2 when there is none to read, 1 when it does not read.
        static func listings(_ folder: BakeoffFolder, console: Console) throws -> [BakeoffListing] {
            #if os(macOS)
                guard !ABOMetadataIndexer.listingFiles(under: folder.abo.appending(path: "listings")).isEmpty else {
                    console.error(
                        "No listings_*.json.gz files are under \(folder.abo.path)/listings. Download abo-listings.tar "
                            + "and abo-images-small from Amazon Berkeley Objects and unpack them in datasets/abo.")
                    throw ExitCode(2)
                }
                do {
                    return try ABOBakeoffReader.read(abo: folder.abo)
                } catch {
                    console.error("ABO could not be read: \(error.localizedDescription)")
                    throw ExitCode(1)
                }
            #else
                console.error("The bake-off reads ABO only on macOS.")
                throw ExitCode(2)
            #endif
        }

        /// The profiles the bake-off judges and labels against: the playbook's, with the owner's override, then the
        /// personal profile when there is one, loaded as `atelier design` loads them. Exit 2 when it does not load.
        static func profiles(console: Console) throws -> [DesignProfile] {
            do throws(PlaybookError) {
                let playbook = try PlaybookCommand.load(CommandEnvironment.current.variables)
                return BakeoffProfiles.vocabulary(playbook)
            } catch {
                console.error(error.description)
                throw ExitCode(2)
            }
        }

        /// The top-up in `folder`, nil when none is drawn; exit 1 when it does not read.
        static func topUp(_ folder: BakeoffFolder, console: Console) throws -> BakeoffTopUp? {
            do {
                return try BakeoffTopUp.loadIfDrawn(folder)
            } catch {
                console.error("The top-up at \(folder.topUp.path) does not read: \(error.localizedDescription)")
                throw ExitCode(1)
            }
        }

        /// The sample in `folder`; exit 2 when there is none yet.
        static func sample(_ folder: BakeoffFolder, console: Console) throws -> BakeoffSample {
            guard FileManager.default.fileExists(atPath: folder.sample.path) else {
                console.error("There is no sample at \(folder.sample.path) yet; run `bakeoff sample` first.")
                throw ExitCode(2)
            }
            do {
                return try BakeoffSample.load(folder)
            } catch {
                console.error("The sample at \(folder.sample.path) does not read: \(error.localizedDescription)")
                throw ExitCode(1)
            }
        }

        /// `atelier suggestions bakeoff count`.
        public struct Count: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "count",
                abstract: "Count ABO's furniture listings with a style, a size and a photo, by kind.",
                discussion: """
                    Prints counts only: per candidate kind and per furniture product type, the listings, those with a \
                    style, a parseable size and a photo, and those the sample may draw; then per kind its most common \
                    style values and the profile the style table maps each to. Writes suggestions/bakeoff/counts.json. \
                    Exit 0; 1 when ABO does not read; 2 when there is no ABO folder.
                    """
            )

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                let listings = try Bakeoff.listings(folder, console: console)
                let counts = BakeoffCounts(listings: listings)
                try folder.write(counts, to: folder.counts)
                console.output("\(counts.listings) amazon.com listings.")
                console.output("")
                console.output(
                    "Kind: listings, with a style, with a size, with a photo, eligible, eligible with a style")
                for row in counts.kinds { console.output(Self.line(row)) }
                console.output("")
                console.output("Furniture product types:")
                let furniture = Set(ABOKindTable.furnitureTypes)
                for row in counts.productTypes where furniture.contains(row.name) { console.output(Self.line(row)) }
                for row in counts.kinds {
                    console.output("")
                    console.output("Styles of \(row.name):")
                    for style in counts.styles[row.name, default: []].prefix(15) {
                        console.output("  \(style.style): \(style.count) → \(style.profileID ?? "no profile")")
                    }
                }
                console.output("")
                console.output("Wrote \(folder.counts.path).")
            }

            static func line(_ row: BakeoffCounts.Row) -> String {
                "  \(row.name): \(row.listings), \(row.withStyle), \(row.withSize), \(row.withPhoto), \(row.eligible), "
                    + "\(row.eligibleWithStyle)"
            }
        }

        /// `atelier suggestions bakeoff sample`.
        public struct Sample: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "sample",
                abstract: "Draw the labeled sample and the throughput set, and copy their photos.",
                discussion: """
                    Draws 240 products, eight kinds of thirty, from the listings with a candidate kind, a photo and a \
                    parseable size, and up to 1,000 more for the sustained run; writes suggestions/bakeoff/sample.json \
                    and throughput.json and copies each photo into photos/. Refuses to replace an existing sample \
                    without --replace, since the owner's labels key on it. Exit 0; 1 when ABO or a photo does not \
                    read; 2 when there is no ABO folder or a sample exists.
                    """
            )

            @Option(help: "The seed the sample is drawn with.")
            var seed: UInt64 = 1

            @Flag(help: "Replace an existing sample, which the owner's labels key on.")
            var replace = false

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                if !replace, FileManager.default.fileExists(atPath: folder.sample.path) {
                    console.error(
                        "\(folder.sample.path) exists, and the owner's labels key on it. Pass --replace to draw "
                            + "another.")
                    throw ExitCode(2)
                }
                let listings = try Bakeoff.listings(folder, console: console)
                let sample = BakeoffSample.draw(from: listings, seed: seed)
                let throughput = BakeoffSample.throughputSet(from: listings, excluding: sample, seed: seed)
                #if os(macOS)
                    guard let photoRoot = ABOBakeoffReader.photoRoot(abo: folder.abo) else {
                        console.error("No images are under \(folder.abo.path)/images.")
                        throw ExitCode(2)
                    }
                    do {
                        try FileManager.default.createDirectory(at: folder.photos, withIntermediateDirectories: true)
                        for listing in sample.products.map(\.listing) + throughput {
                            guard let path = listing.photoPath else { continue }
                            let target = folder.photo(of: listing)
                            try? FileManager.default.removeItem(at: target)
                            try FileManager.default.copyItem(at: photoRoot.appending(path: path), to: target)
                        }
                        try folder.write(sample, to: folder.sample)
                        try folder.write(throughput, to: folder.throughput)
                    } catch {
                        console.error("The sample could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                #endif
                console.output("Seed \(seed): \(sample.products.count) products in \(sample.kinds.count) kinds.")
                for kind in sample.kinds {
                    let products = sample.products.filter { $0.kind == kind }
                    let unstyled = products.filter { $0.listing.styles.isEmpty }.count
                    console.output("  \(kind.rawValue): \(products.count) (\(unstyled) with no style)")
                }
                console.output("Throughput set: \(throughput.count) listings.")
                console.output("Wrote \(folder.sample.path) and \(folder.throughput.path), and the photos.")
            }
        }

        /// `atelier suggestions bakeoff topup`.
        public struct TopUp: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "topup",
                abstract: "Draw the top-up set for the styles the labeling set barely covered, and copy its photos.",
                discussion: """
                    Draws about 56 products outside the sample, from the listings the sample may draw, by each style's \
                    words in ABO's style, name, keywords and bullets (decision 856): six each of Japandi, \
                    Scandinavian, Coastal, Retro, Rustic, Industrial, Eclectic and Bohemian, and Minimalist, five Art \
                    Deco and three Mediterranean. Writes suggestions/bakeoff/topup.json and copies each photo into \
                    photos/; prints counts only. The sample and the labels are left as they are. Refuses to replace \
                    an existing top-up without --replace, since the owner's labels key on it. Exit 0; 1 when ABO or a \
                    photo does not read; 2 when there is no ABO folder or sample, or a top-up exists.
                    """
            )

            @Option(help: "The seed the top-up is drawn with.")
            var seed: UInt64 = BakeoffTopUp.defaultSeed

            @Flag(help: "Replace an existing top-up, which the owner's labels key on.")
            var replace = false

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                let sample = try Bakeoff.sample(folder, console: console)
                if !replace, FileManager.default.fileExists(atPath: folder.topUp.path) {
                    console.error(
                        "\(folder.topUp.path) exists, and the owner's labels key on it. Pass --replace to draw "
                            + "another.")
                    throw ExitCode(2)
                }
                let listings = try Bakeoff.listings(folder, console: console)
                let topUp = BakeoffTopUp.draw(from: listings, excluding: sample, seed: seed)
                #if os(macOS)
                    guard let photoRoot = ABOBakeoffReader.photoRoot(abo: folder.abo) else {
                        console.error("No images are under \(folder.abo.path)/images.")
                        throw ExitCode(2)
                    }
                    do {
                        try FileManager.default.createDirectory(at: folder.photos, withIntermediateDirectories: true)
                        for listing in topUp.products.map(\.listing) {
                            guard let path = listing.photoPath else { continue }
                            let target = folder.photo(of: listing)
                            try? FileManager.default.removeItem(at: target)
                            try FileManager.default.copyItem(at: photoRoot.appending(path: path), to: target)
                        }
                        try folder.write(topUp, to: folder.topUp)
                    } catch {
                        console.error("The top-up could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                #endif
                console.output("Seed \(seed): \(topUp.products.count) products.")
                for quota in BakeoffTopUp.quotas {
                    let products = topUp.products.filter { $0.profileID == quota.profileID }
                    var kinds: [String: Int] = [:]
                    for product in products { kinds[product.kind.rawValue, default: 0] += 1 }
                    let byKind = kinds.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
                        .joined(separator: ", ")
                    console.output(
                        "  \(quota.profileID): \(products.count) of \(quota.count), "
                            + "\(products.filter(\.styleTagged).count) by ABO's style (\(byKind.isEmpty ? "none" : byKind))"
                    )
                }
                console.output("Wrote \(folder.topUp.path) and the photos.")
            }
        }

        /// `atelier suggestions bakeoff page`.
        public struct Page: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "page",
                abstract: "Write a labeling page for the owner.",
                discussion: """
                    Writes suggestions/bakeoff/label-<set>.html, which shows the set's products from the sample with \
                    their photos and keeps each label in the browser; "Export labels" downloads labels.json for \
                    `bakeoff import-labels`. The pilot is the first 20; the rest, the next 100, waits until all 20 \
                    pilot labels are imported; labeling is all 120 on one page, the pilot first, sharing the pilot \
                    page's labels in the browser; topup is the top-up's products on a page of their own (decision \
                    856). Exit 0; 2 without a sample, before the pilot is labeled or, for topup, before \
                    `bakeoff topup`.
                    """
            )

            @Option(help: "The set: pilot, rest, labeling (all 120), topup, or attributes (with --run).")
            var set: String = LabelingSet.pilot.rawValue

            @Option(help: "The run whose attributes the attributes set checks, or whose best fits a page reveals.")
            var run: String?

            @Flag(help: "Reveal a run judged under another vocabulary than the playbook's, with a warning.")
            var allowVocabularyChange = false

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                guard let labelingSet = LabelingSet(rawValue: set) else {
                    throw ArgumentParser.ValidationError(
                        "--set must be pilot, rest, labeling, topup or attributes, not '\(set)'.")
                }
                let folder = Bakeoff.folder
                let sample = try Bakeoff.sample(folder, console: console)
                let profiles = try Bakeoff.profiles(console: console)
                do throws(LabelingPageError) {
                    if allowVocabularyChange, labelingSet != .attributes, let run,
                        let found = try? BakeoffProfiles.differences(run: run, in: folder, profiles: profiles),
                        !found.isEmpty
                    {
                        console.error(
                            "Warning: " + BakeoffVocabularyChange(differences: [run: found]).description)
                    }
                    let url = try LabelingPage.write(
                        sample: sample, set: labelingSet, profiles: profiles, folder: folder, run: run,
                        allowVocabularyChange: allowVocabularyChange)
                    console.output("Wrote \(url.path). Open it in a browser to label the products.")
                    if let run, let info = try? BakeoffCallLog(folder: folder.run(named: run)).info() {
                        console.output(
                            "Its model judgments come from the run \(run), judged under prompt version "
                                + "\(info.judgedPromptVersion).")
                    }
                } catch {
                    console.error(error.description)
                    switch error {
                    case .pilotNotLabeled, .runNotJudged, .vocabularyChanged, .topUpNotDrawn: throw ExitCode(2)
                    case .unwritable, .unreadable: throw ExitCode(1)
                    }
                }
            }
        }

        /// `atelier suggestions bakeoff import-labels`.
        public struct ImportLabels: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "import-labels",
                abstract: "Import the labels a labeling page exported.",
                discussion: """
                    Keeps the newer label of each product and every earlier label the file lacks, in \
                    suggestions/bakeoff/labels.json; prints how many were added, replaced and unchanged. Refuses the \
                    whole file when it names a product outside the sample and the top-up, or a profile that is not \
                    loaded. Exit 0; 1 \
                    when it is refused; 2 without a sample.
                    """
            )

            @Argument(help: "The labels.json the page exported.")
            var file: String

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                let folder = Bakeoff.folder
                let sample = try Bakeoff.sample(folder, console: console)
                let topUp = try Bakeoff.topUp(folder, console: console)
                let profiles = try Bakeoff.profiles(console: console)
                do throws(BakeoffLabelsError) {
                    let summary = try BakeoffLabels.import(
                        from: URL(fileURLWithPath: file), into: folder, sample: sample, topUp: topUp,
                        profileIDs: Set(profiles.map(\.id)))
                    let labels = (try? BakeoffLabels.load(folder)) ?? [:]
                    let pilot = sample.products.filter {
                        LabelingSet.pilot.orders.contains($0.labelOrder)
                            && labels[$0.listing.itemID]?.hasStyleLabel == true
                    }.count
                    console.output(
                        "\(summary.added) added, \(summary.replaced) replaced, \(summary.unchanged) unchanged. "
                            + "\(labels.values.filter(\.hasStyleLabel).count) products labeled, \(pilot) of 20 in the pilot."
                    )
                    if !summary.unknownAlsoFits.isEmpty {
                        console.error(
                            "Warning: kept also fits naming profiles not loaded: "
                                + "\(summary.unknownAlsoFits.joined(separator: ", ")).")
                    }
                } catch {
                    console.error(error.description)
                    throw ExitCode(1)
                }
            }
        }

        /// `atelier suggestions bakeoff judge`.
        public struct Judge: AsyncParsableCommand, Sendable {
            public static let configuration = CommandConfiguration(
                commandName: "judge",
                abstract: "Judge a set's products' style with one arm, resumably.",
                discussion: """
                    Arms: photo-and-text and text-only run on pcc, through the signed CLI (`just suggestions …`); \
                    on-device runs on the on-device model. Sets: sample (the 240), throughput (the unlabeled set), \
                    repeat (the sample's first 40, judged again at least 20 hours after the arm's sample run \
                    ended), labeling (the labeling page's 120, whose best fits `page --run` reveals) and topup (the \
                    top-up's products, decision 856). Each call \
                    is a line in suggestions/bakeoff/runs/<name>/calls.jsonl and each judgment in \
                    judgments.jsonl; the ledger gets one summary per run of the command. A throttle waits 60 s, \
                    doubling to 960 s, and three in a row at 960 s stop the pass; run it again with the same name to \
                    resume. --prompt-version picks the judge's prompt (default 1; 2 calls a style typical only \
                    when the product plainly belongs to it); a run keeps the version it began with. Ctrl-C stops \
                    it, counting the calls made. Exit 0 when it ends, finished or at a limit; 3 \
                    when throttled; 130 when interrupted; 2 on a usage error.
                    """
            )

            @Option(help: "The arm: photo-and-text, text-only or on-device.")
            var arm: String

            @Option(help: "The model: pcc, or on-device for the on-device arm.")
            var model: String

            @Option(help: "The set: sample, throughput, repeat, labeling or topup.")
            var set: String

            @Option(help: "The run's name; the same name resumes it.")
            var name: String

            @Option(help: "How many calls at once.")
            var concurrency: Int = 1

            @Option(help: "Stop after this many calls.")
            var limit: Int?

            @Option(help: "Stop after this many hours.")
            var hours: Double?

            @Option(
                help: ArgumentHelp(
                    "The judge's prompt version: 1, or 2 for the stricter typical (decision 855).",
                    valueName: "version"))
            var promptVersion: Int = StyleJudgePrompt.version

            public init() {}

            public func run() async throws {
                try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
            }

            func execute(console: Console) async throws {
                guard let arm = BakeoffArm(rawValue: arm) else {
                    throw ArgumentParser.ValidationError(
                        "--arm must be photo-and-text, text-only or on-device, not '\(self.arm)'.")
                }
                guard let set = BakeoffSet(rawValue: set) else {
                    throw ArgumentParser.ValidationError(
                        "--set must be sample, throughput, repeat, labeling or topup, not '\(self.set)'.")
                }
                let expected = arm == .onDevice ? "on-device" : "pcc"
                guard model == expected else {
                    throw ArgumentParser.ValidationError("The \(arm.rawValue) arm runs on \(expected), not \(model).")
                }
                guard StyleJudgePrompt.versions.contains(promptVersion) else {
                    throw ArgumentParser.ValidationError(
                        "--prompt-version must be from \(StyleJudgePrompt.versions.lowerBound) to "
                            + "\(StyleJudgePrompt.versions.upperBound), not \(promptVersion).")
                }
                guard concurrency >= 1, limit.map({ $0 >= 1 }) ?? true, hours.map({ $0 > 0 }) ?? true else {
                    throw ArgumentParser.ValidationError("--concurrency, --limit and --hours must be positive.")
                }
                guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else {
                    throw ArgumentParser.ValidationError("--name must be a plain folder name, not '\(name)'.")
                }
                let environment = CommandEnvironment.current
                let folder = Bakeoff.folder
                guard FileManager.default.fileExists(atPath: folder.sample.path) else {
                    console.error("There is no sample at \(folder.sample.path) yet; run `bakeoff sample` first.")
                    throw ExitCode(2)
                }
                if set == .topup, !FileManager.default.fileExists(atPath: folder.topUp.path) {
                    console.error("There is no top-up at \(folder.topUp.path) yet; run `bakeoff topup` first.")
                    throw ExitCode(2)
                }
                let profiles = try Bakeoff.profiles(console: console)
                let descriptor = try environment.descriptor(model)
                let languageModel: any LanguageModel
                do {
                    languageModel = try descriptor.make()
                } catch {
                    console.error("\(model) could not be made: \(error)")
                    throw ExitCode(2)
                }
                let pass = BakeoffPass(
                    folder: folder, name: name, arm: arm, set: set, model: languageModel, modelName: descriptor.name,
                    billing: descriptor.billing, concurrency: concurrency, profiles: profiles,
                    promptVersion: promptVersion, ledger: try environment.ledger(cap: nil), limit: limit,
                    maximumDuration: hours.map { .seconds($0 * 3600) })
                let summary: BakeoffPassSummary
                do {
                    summary = try await pass.run()
                } catch let error as BakeoffPassError {
                    console.error(error.description)
                    throw ExitCode(2)
                }
                let failures = summary.failed.sorted { $0.key.rawValue < $1.key.rawValue }
                    .map { "\($0.value) \($0.key.rawValue)" }.joined(separator: ", ")
                console.output(
                    "\(name): \(summary.calls) calls, \(summary.succeeded) judged, "
                        + "\(failures.isEmpty ? "no failures" : failures); \(summary.remaining) products left. "
                        + "Status: \(summary.status.rawValue).")
                if summary.missingPhotos > 0 {
                    console.output(
                        "\(summary.missingPhotos) products skipped without a call: their photo under "
                            + "\(folder.photos.path) does not read. They stay unjudged until their photos read again.")
                }
                switch summary.status {
                case .finished, .stoppedAtLimit, .stoppedAtTime, .incomplete: return
                case .throttled: throw ExitCode(3)
                case .interrupted: throw ExitCode(130)
                }
            }
        }

        /// `atelier suggestions bakeoff prints`.
        public struct Prints: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "prints",
                abstract: "Make Vision feature prints of the sample's photos, for the taste arm.",
                discussion: """
                    Writes suggestions/bakeoff/prints.json: per sampled product, the feature print of its photo at a \
                    pinned Vision request revision. Local and free: no model call. Exit 0; 1 when it cannot be \
                    written; 2 without a sample.
                    """
            )

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                #if os(macOS)
                    let folder = Bakeoff.folder
                    let sample = try Bakeoff.sample(folder, console: console)
                    var prints: [String: [Float]] = [:]
                    var failed = 0
                    for listing in sample.products.map(\.listing) {
                        if let print = try? FeaturePrinter.print(of: folder.photo(of: listing)) {
                            prints[listing.itemID] = print
                        } else {
                            failed += 1
                        }
                    }
                    do {
                        try folder.write(
                            BakeoffPrints(revision: FeaturePrinter.revision, prints: prints), to: folder.prints)
                    } catch {
                        console.error("The prints could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                    console.output("\(prints.count) photos printed, \(failed) failed. Wrote \(folder.prints.path).")
                #else
                    console.error("Feature prints need Vision, on macOS.")
                    throw ExitCode(2)
                #endif
            }
        }

        /// `atelier suggestions bakeoff report`.
        public struct Report: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "report",
                abstract: "Write the bake-off's report: counts, rates and intervals only.",
                discussion: """
                    Reads the sample, the owner's labels, every run under suggestions/bakeoff/runs/ and the prints, \
                    and prints the report as Markdown, or writes it to --output. It names no product: only counts, \
                    rates, kinds, profile IDs and run names. Each model arm reads its run with the most judgments, \
                    named with the prompt version it judged under, and with it the arm's top-up run of that version \
                    with the most judgments, so the labeling set and the top-up are graded together (decision 856); \
                    --prompt-version reads only runs of that version. A run judged under another vocabulary than the \
                    playbook's is refused unless --allow-vocabulary-change. Exit 0; 2 without a sample or on a \
                    changed vocabulary.
                    """
            )

            @Option(help: "Write the report here instead of printing it.")
            var output: String?

            @Flag(help: "Report on runs judged under another vocabulary than the playbook's, with a warning.")
            var allowVocabularyChange = false

            @Option(
                help: ArgumentHelp(
                    "Read only the model arms' runs judged under this prompt version.", valueName: "version"))
            var promptVersion: Int?

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                if let promptVersion, !StyleJudgePrompt.versions.contains(promptVersion) {
                    throw ArgumentParser.ValidationError(
                        "--prompt-version must be from \(StyleJudgePrompt.versions.lowerBound) to "
                            + "\(StyleJudgePrompt.versions.upperBound), not \(promptVersion).")
                }
                let folder = Bakeoff.folder
                _ = try Bakeoff.sample(folder, console: console)
                let profiles = try Bakeoff.profiles(console: console)
                let markdown: String
                do {
                    if allowVocabularyChange {
                        let differences = try BakeoffProfiles.differences(in: folder, profiles: profiles)
                        if !differences.isEmpty {
                            console.error("Warning: " + BakeoffVocabularyChange(differences: differences).description)
                        }
                    }
                    markdown = BakeoffReport.markdown(
                        try BakeoffResults.compute(
                            folder: folder, profiles: profiles, allowVocabularyChange: allowVocabularyChange,
                            promptVersion: promptVersion))
                } catch let change as BakeoffVocabularyChange {
                    console.error(change.description)
                    throw ExitCode(2)
                } catch {
                    console.error("The bake-off's files could not be read: \(error.localizedDescription)")
                    throw ExitCode(1)
                }
                if let output {
                    do {
                        try Data(markdown.utf8).write(to: URL(fileURLWithPath: output), options: .atomic)
                    } catch {
                        console.error("\(output) could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                    console.output("Wrote \(output).")
                } else {
                    console.output(markdown)
                }
            }
        }

        /// `atelier suggestions bakeoff synthesize`.
        public struct Synthesize: AsyncParsableCommand {
            public static let configuration = CommandConfiguration(
                commandName: "synthesize",
                abstract: "Write a made-up ABO folder, to try the bake-off without the owner's data.",
                discussion: """
                    Writes <output>/datasets/abo/ as the owner's unpacks: made-up listings of eight kinds with styles, \
                    sizes and drawn photos, and a few that cannot be sampled. Point ATELIER_DATA_DIR at <output> to \
                    run the other bake-off commands over it. Exit 0; 2 when the folder holds an ABO folder already.
                    """
            )

            @Option(help: "The data directory to write into.")
            var output: String

            public init() {}

            public func run() async throws { try execute(console: .standard) }

            func execute(console: Console) throws {
                #if os(macOS)
                    let abo = URL(fileURLWithPath: output).appending(path: "datasets/abo")
                    guard !FileManager.default.fileExists(atPath: abo.path) else {
                        console.error("\(abo.path) exists; choose an empty folder.")
                        throw ExitCode(2)
                    }
                    let kinds: [(type: String, name: String)] = [
                        ("SOFA", "Sofa"), ("RUG", "Area Rug"), ("BED", "Platform Bed"), ("CHAIR", "Dining Chair"),
                        ("CHAIR", "Accent Chair"), ("TABLE", "Coffee Table"), ("TABLE", "End Table"),
                        ("LAMP", "Floor Lamp"), ("TABLE", "Dining Table"),
                    ]
                    let styles = ["Mid-Century Modern", "Bohemian", "Japandi", "Traditional", "Modern", "Rustic"]
                    var listings: [SyntheticABOFolder.Listing] = []
                    for (kindIndex, kind) in kinds.enumerated() {
                        for index in 0..<36 {
                            listings.append(
                                .init(
                                    itemID: String(format: "B0MADE%02d%02d", kindIndex, index),
                                    name: "Made-Up \(kind.name) No. \(index)", productType: kind.type,
                                    styles: index % 3 == 0 ? [] : [styles[(index / 3) % styles.count]],
                                    inches: (30 + Double(index % 7) * 6, 20 + Double(index % 5) * 4, 30)))
                        }
                    }
                    listings.append(
                        .init(itemID: "B0MADENOPIC", name: "Made-Up Unseen Sofa", productType: "SOFA", photo: .noRow))
                    listings.append(.init(itemID: "B0MADESHOE", name: "Made-Up Sneaker", productType: "SHOES"))
                    do {
                        try SyntheticABOFolder.write(listings, to: abo)
                    } catch {
                        console.error("The made-up folder could not be written: \(error.localizedDescription)")
                        throw ExitCode(1)
                    }
                    console.output("Wrote \(listings.count) made-up listings to \(abo.path).")
                #else
                    console.error("The made-up ABO folder is written only on macOS.")
                    throw ExitCode(2)
                #endif
            }
        }
    }
}
