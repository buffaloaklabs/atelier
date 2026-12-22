import ArgumentParser
import AtelierCore
import AtelierEvals
import AtelierStudio
import Foundation

/// `atelier taste`: the owner's ratings and choices, read from the taste log (decisions 1248 and 1249).
///
/// The log is `ATELIER_DATA_DIR/taste/`. `import-eval-ratings` adds to it; the others write nothing.
public struct TasteCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "taste",
        abstract: "Read what the taste log says of the layouts you rated, kept and deleted.",
        discussion: "The log is ATELIER_DATA_DIR/taste/. No command here calls a model or changes a profile.",
        subcommands: [ImportEvalRatings.self, Agreement.self, Proposals.self]
    )

    public init() {}

    /// The log the environment names.
    private static var log: TasteLog { .live(environment: CommandEnvironment.current.variables) }

    /// Runs `body`, or exits 2 with the store's error on `errors`.
    private static func reading<Value>(
        errors: inout some TextOutputStream, _ body: () throws(TasteStoreError) -> Value
    ) throws -> Value {
        do throws(TasteStoreError) {
            return try body()
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
    }

    private static func json(_ value: some Encodable) throws -> String {
        String(decoding: try ContractCoding.encoder.encode(value), as: UTF8.self)
    }

    // MARK: - import-eval-ratings

    /// `atelier taste import-eval-ratings <run-dir>`.
    struct ImportEvalRatings: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "import-eval-ratings",
            abstract: "Add an eval run's ratings to the taste log, each layout measured by this build.",
            discussion: """
                Reads the run's ratings.json, which atelier eval import-ratings writes, and its layouts. A rating the \
                log has already is skipped, so the command may be run again after rating more. Exits 0, or 2 on a \
                usage or load error.
                """)

        @Argument(help: ArgumentHelp("The run's directory.", valueName: "run-dir"))
        var runDirectory: String

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let environment = CommandEnvironment.current
            let store = try EvalCommand.store(runDirectory)
            let name = store.root.standardizedFileURL.lastPathComponent
            guard TasteEvalImport.isRunName(name) else {
                throw ArgumentParser.ValidationError("\(runDirectory) has no name to record its ratings under.")
            }
            let run = EvalRunLayouts(store: store, fixtures: try environment.fixtures())
            let ratings: [Rating]
            do {
                ratings = try Ratings.load(from: store)
            } catch {
                print("\(error)", to: &errors)
                throw ExitCode(2)
            }
            if let wrong = ratings.first(where: { !(0...5).contains($0.stars) }) {
                let error = RatingsError.starsOutOfRange(caseID: wrong.caseID, model: wrong.model, stars: wrong.stars)
                print(error.description, to: &errors)
                throw ExitCode(2)
            }

            var unrated = 0
            var missing = 0
            var rated: [EvalRatedLayout] = []
            for (key, rating) in Self.latest(ratings) {
                if rating.stars == 0 {
                    unrated += 1
                } else if let found = run.layout(key: key) {
                    rated.append(
                        EvalRatedLayout(
                            key: key, stars: rating.stars, note: rating.notes, ratedAt: rating.ratedAt,
                            room: found.room, layout: found.layout))
                } else {
                    missing += 1
                }
            }
            let log = TasteCommand.log
            let read = try TasteCommand.reading(errors: &errors) { () throws(TasteStoreError) in try log.events() }
            let repeated = rated.filter { TasteEvalImport.isImported($0, run: name, existing: read.events) }.count
            let events = TasteEvalImport.events(rated, run: name, existing: read.events)
            // What is neither new nor held already did not validate in its room.
            missing += rated.count - repeated - events.count
            for (index, event) in events.enumerated() {
                do throws(TasteStoreError) {
                    try log.append(event)
                } catch {
                    print(error.description, to: &errors)
                    print("Imported \(index) of \(events.count) ratings; run it again for the rest.", to: &errors)
                    throw ExitCode(2)
                }
            }
            print("Imported \(events.count == 1 ? "1 rating" : "\(events.count) ratings") from \(name).", to: &output)
            print(
                "Skipped: \(repeated) imported already, \(unrated) without stars, \(missing) whose room or layout is "
                    + "missing or does not validate.", to: &output)
            if let skipped = TasteText.skippedLine(read.skipped) { print(skipped, to: &output) }
        }

        /// Each outcome's rating by its key, in the file's order: the latest when a file written by hand has several.
        private static func latest(_ ratings: [Rating]) -> [(key: String, rating: Rating)] {
            var result: [(key: String, rating: Rating)] = []
            for rating in ratings {
                let key = CaseOutcome.key(
                    caseID: rating.caseID, model: rating.model, path: rating.path, profileID: rating.profileID)
                if let index = result.firstIndex(where: { $0.key == key }) {
                    if rating.ratedAt >= result[index].rating.ratedAt { result[index].rating = rating }
                } else {
                    result.append((key, rating))
                }
            }
            return result
        }
    }

    // MARK: - agreement

    /// `atelier taste agreement`.
    struct Agreement: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "agreement",
            abstract: "Print how far the soft score and each soft rule agree with your stars.",
            discussion: """
                Spearman's rank correlation over every rated layout, with a 95% bootstrap interval, then each soft \
                rule's over the layouts it judges, lowest first. A layout still in the house, or in its eval run under \
                ATELIER_DATA_DIR/evals/, is scored again by this build; another has the scores it had when rated. It is \
                a measurement only and writes nothing. Exits 0, 1 with fewer than 3 rated layouts, or 2 on a load \
                error.
                """)

        @Option(help: ArgumentHelp("The house whose layouts are scored again.", valueName: "dir"))
        var house: String?

        @Flag(help: "Print the numbers as JSON.")
        var json = false

        private struct Document: Encodable {
            var agreement: TasteAgreement
            var skippedLines: Int
        }

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let environment = CommandEnvironment.current
            let read = try TasteCommand.reading(errors: &errors) { () throws(TasteStoreError) in
                try TasteCommand.log.events()
            }
            let folder =
                house.map { URL(fileURLWithPath: $0) } ?? House.standardURL(environment: environment.variables)
            var layouts = RatedLayouts(house: folder, environment: environment)
            // The houses the layouts rated in the studio are in, by their keys.
            var ratedHouses: Set<String> = []
            let agreement = TasteAgreement.measure(events: read.events) { event in
                if case .rated(let rating) = event.kind, rating.evalRun == nil { ratedHouses.insert(event.house) }
                return layouts.snapshot(for: event)
            }
            if house != nil, layouts.houseKey == nil {
                print("\(folder.path) could not be read as a house; its layouts keep the scores logged.", to: &errors)
            } else if !ratedHouses.isEmpty, !ratedHouses.contains(where: { $0 == layouts.houseKey }) {
                print(
                    "The house you rated layouts in is not at \(folder.path), or has another name now, so its layouts "
                        + "keep the scores logged; name its folder with --house.", to: &errors)
            }
            if json {
                print(
                    try TasteCommand.json(Document(agreement: agreement, skippedLines: read.skipped)), to: &output)
            } else {
                for line in Self.lines(agreement) { print(line, to: &output) }
                if let skipped = TasteText.skippedLine(read.skipped) { print(skipped, to: &output) }
            }
            guard agreement.count >= RankCorrelation.minimumPairs else { throw ExitCode.failure }
        }

        private static func lines(_ agreement: TasteAgreement) -> [String] {
            var lines = [TasteText.agreementLine(agreement)]
            if !agreement.rules.isEmpty {
                lines.append("Each soft rule against the stars, over the layouts it judges, lowest first:")
            }
            for rule in agreement.rules {
                let rho = TasteText.correlation(rule.rho)
                let name = RuleCatalog.displayName(of: RuleID(rawValue: rule.ruleID))
                let padding = String(repeating: " ", count: max(0, 5 - rho.count))
                lines.append("  ρ \(padding)\(rho)  \(rule.count) layouts  \(name) (\(rule.ruleID))")
            }
            switch agreement.rulesWithoutCorrelation {
            case 0: break
            case 1: lines.append("1 rule is left out: its scores, or its layouts' stars, are all the same.")
            case let count:
                lines.append("\(count) rules are left out: their scores, or their layouts' stars, are all the same.")
            }
            return lines
        }
    }

    // MARK: - proposals

    /// `atelier taste proposals`.
    struct Proposals: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "proposals",
            abstract: "Print the targets your ratings and choices propose for your personal profile.",
            discussion: """
                Fits every measure from the layouts you liked and disliked, and prints the proposed targets, those a \
                design rule marks down and why each other measure has none. It writes nothing, and no proposal takes \
                effect until you accept it. Exits 0, or 2 when the log, learned.json or the playbook cannot be loaded.
                """)

        @Flag(help: "Print the fit as JSON.")
        var json = false

        func run() throws {
            var output = StandardOutput()
            var errors = StandardError()
            try run(output: &output, errors: &errors)
        }

        func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
            let log = TasteCommand.log
            let (read, learned) = try TasteCommand.reading(errors: &errors) { () throws(TasteStoreError) in
                (try log.events(), try log.learned())
            }
            let playbook: Playbook
            do throws(PlaybookError) {
                playbook = try PlaybookCommand.load(CommandEnvironment.current.variables)
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            let result = TasteFit.fit(
                samples: TasteEvidence.samples(from: read.events),
                handEdits: TasteEvidence.handEdits(from: read.events),
                handWritten: playbook.handWrittenPersonal, learned: learned)
            let counts = TasteEvidence.counts(from: read.events)
            if json {
                print(try TasteCommand.json(Document(result, counts: counts, skipped: read.skipped)), to: &output)
                return
            }
            print("\(TasteText.countsLine(counts)).", to: &output)
            if let skipped = TasteText.skippedLine(read.skipped) { print(skipped, to: &output) }
            for line in Self.lines(result, accepted: Set(learned.targets.map(\.tendency.measure))) {
                print(line, to: &output)
            }
        }

        /// A measure in `accepted`, one with an accepted target, is listed only when it has a new proposal, as in the
        /// Taste tab; `--json` prints the whole fit.
        private static func lines(_ result: TasteFitResult, accepted: Set<TendencyMeasure>) -> [String] {
            func name(_ measure: TendencyMeasure) -> String { "\(measure.displayName) (\(measure.rawValue))" }
            var lines = ["", result.proposals.isEmpty ? "Proposed: nothing yet." : "Proposed:"]
            for proposal in result.proposals {
                lines.append("  \(name(proposal.measure)): \(TasteText.range(proposal.proposed))")
                if let current = proposal.current {
                    lines.append(
                        "    "
                            + (proposal.currentIsHandWritten
                                ? TasteText.yourProfileSays(current)
                                : "The target you accepted: \(TasteText.range(current))."))
                }
                lines.append(
                    "    \(proposal.liked.count) liked, \(proposal.disliked.count) disliked. "
                        + TasteText.strengthLine(proposal.strength, disliked: proposal.disliked.count))
                lines.append("    \(TasteText.roomTypesLine(proposal.roomTypes)).")
                if let handEdits = proposal.handEdits {
                    lines.append("    \(TasteText.handEditLine(handEdits, measure: proposal.measure))")
                }
            }
            let markedDown = result.dropped.filter { !accepted.contains($0.measure) }
            if !markedDown.isEmpty {
                lines += ["", "Marked down by a design rule, so not proposed:"]
                for dropped in markedDown {
                    lines.append(
                        "  \(name(dropped.measure)): \(TasteText.range(dropped.proposed)). \(dropped.conflict.reason)")
                }
            }
            let silent = TendencyMeasure.allCases.filter { !accepted.contains($0) }.compactMap { measure in
                result.silent[measure].map { "  \(name(measure)): \(TasteText.silenceLine($0))" }
            }
            if !silent.isEmpty { lines += ["", "Not proposed:"] + silent }
            return lines
        }

        /// The fit as `--json` prints it, each list in `TendencyMeasure.allCases` order.
        private struct Document: Encodable {
            struct Proposal: Encodable {
                var proposed: Tendency
                var current: Tendency?
                var currentIsHandWritten: Bool
                var strength: String
                var liked: [Double]
                var disliked: [Double]
                var roomTypes: [RoomType]
                var handEdits: HandEdits?
            }
            struct HandEdits: Encodable {
                var raised: Int
                var lowered: Int
                var total: Int
            }
            struct Dropped: Encodable {
                var proposed: Tendency
                var ruleID: RuleID
                var reason: String
            }
            struct Silent: Encodable {
                var measure: TendencyMeasure
                var reason: String
                /// The liked layouts that read the measure, when they are too few.
                var liked: Int?
                /// The liked and disliked layouts at which a declined proposal may return.
                var revisitAt: Int?

                init(_ measure: TendencyMeasure, _ silence: TasteSilence) {
                    self.measure = measure
                    switch silence {
                    case .tooFewLiked(let count): (reason, liked) = ("tooFewLiked", count)
                    case .indifferent: reason = "indifferent"
                    case .sameAsAccepted: reason = "sameAsAccepted"
                    case .declined(let count): (reason, revisitAt) = ("declined", count)
                    }
                }
            }

            var rated: Int
            var kept: Int
            var discarded: Int
            var skippedLines: Int
            var proposals: [Proposal]
            var dropped: [Dropped]
            var silent: [Silent]

            init(_ result: TasteFitResult, counts: TasteCounts, skipped: Int) {
                (rated, kept, discarded, skippedLines) = (counts.rated, counts.kept, counts.discarded, skipped)
                proposals = result.proposals.map { proposal in
                    Proposal(
                        proposed: proposal.proposed, current: proposal.current,
                        currentIsHandWritten: proposal.currentIsHandWritten, strength: proposal.strength.rawValue,
                        liked: proposal.liked, disliked: proposal.disliked, roomTypes: proposal.roomTypes,
                        handEdits: proposal.handEdits.map {
                            HandEdits(raised: $0.raised, lowered: $0.lowered, total: $0.total)
                        })
                }
                dropped = result.dropped.map {
                    Dropped(proposed: $0.proposed, ruleID: $0.conflict.ruleID, reason: $0.conflict.reason)
                }
                silent = TendencyMeasure.allCases.compactMap { measure in
                    result.silent[measure].map { Silent(measure, $0) }
                }
            }
        }
    }
}

/// An eval run's layouts by their outcomes' keys, each with its case's fixture room. The run's store keeps the latest
/// outcome of each key and one layout file for it, the one its report shows and the owner rated.
private struct EvalRunLayouts {
    private let store: EvalRunStore
    private let fixtures: FixtureCatalog
    private let outcomes: [String: CaseOutcome]
    /// Each case's fixture room by the case's ID.
    private let rooms: [String: String]

    init(store: EvalRunStore, fixtures: FixtureCatalog) {
        self.store = store
        self.fixtures = fixtures
        outcomes = Dictionary(store.outcomes().map { ($0.key, $0) }, uniquingKeysWith: { $1 })
        rooms = Dictionary(
            ((try? store.runInfo())?.cases ?? []).map { ($0.id, $0.room) }, uniquingKeysWith: { $1 })
    }

    /// `nil` when the run has no such outcome, or its room or layout is missing or cannot be read.
    func layout(key: String) -> (room: Room, layout: Layout)? {
        guard let outcome = outcomes[key], let name = rooms[outcome.caseID], let room = try? fixtures.room(name),
            let data = try? Data(contentsOf: store.layoutURL(for: outcome)),
            let layout = try? ContractCoding.decoder.decode(Layout.self, from: data)
        else { return nil }
        return (room, layout)
    }
}

/// The rated layouts that still exist, scored by this build. A studio rating's layout is looked for in the house among
/// its room's layouts, by digest, and an imported one's in its eval run, under its outcome's key. Files are read and
/// never written, and one that cannot be read is a layout not found.
private struct RatedLayouts {
    private let house: (house: House, key: String)?
    private let evals: URL
    private let fixtures: FixtureCatalog?
    /// The house's rooms read so far by slug, each as its layouts by digest; a room that cannot be read has none.
    private var rooms: [String: [String: (room: Room, layout: Layout)]] = [:]
    /// The runs read so far.
    private var runs: [String: EvalRunLayouts] = [:]

    init(house folder: URL, environment: CommandEnvironment) {
        if let house = try? House.open(at: folder), let name = try? house.manifest().name {
            self.house = (house, TasteHouseKey.of(houseName: name))
        } else {
            house = nil
        }
        evals = environment.dataDirectory.appending(path: "evals")
        fixtures = try? environment.fixtures()
    }

    /// The key of the house read; `nil` when none could be.
    var houseKey: String? { house?.key }

    /// The layout `event` rated, measured again; `nil` when it is not found as it was rated.
    mutating func snapshot(for event: TasteEvent) -> TasteSnapshot? {
        guard case .rated(let rating) = event.kind else { return nil }
        let digest = rating.snapshot.digest
        let found: (room: Room, layout: Layout)?
        if let run = rating.evalRun {
            found = event.variant.flatMap { evalLayout(key: $0, run: run) }
        } else {
            found = houseLayout(digest, room: event.room, house: event.house)
        }
        guard let found, TasteSnapshot.digest(of: found.layout) == digest else { return nil }
        return try? TasteSnapshot.make(room: found.room, layout: found.layout)
    }

    private mutating func evalLayout(key: String, run name: String) -> (room: Room, layout: Layout)? {
        guard let fixtures, TasteEvalImport.isRunName(name) else { return nil }
        let run =
            runs[name] ?? EvalRunLayouts(store: EvalRunStore(root: evals.appending(path: name)), fixtures: fixtures)
        runs[name] = run
        return run.layout(key: key)
    }

    private mutating func houseLayout(
        _ digest: String, room slug: String, house key: String
    ) -> (room: Room, layout: Layout)? {
        guard let house, house.key == key else { return nil }
        let layouts = rooms[slug] ?? Self.layouts(inRoom: slug, of: house.house)
        rooms[slug] = layouts
        return layouts[digest]
    }

    private static func layouts(inRoom slug: String, of house: House) -> [String: (room: Room, layout: Layout)] {
        guard let store = try? house.store(forRoom: slug), let room = try? store.room(),
            let variants = try? store.manifest().variants
        else { return [:] }
        var layouts: [String: (room: Room, layout: Layout)] = [:]
        for variant in variants {
            guard let layout = try? store.layout(variant: variant.name) else { continue }
            layouts[TasteSnapshot.digest(of: layout)] = (room, layout)
        }
        return layouts
    }
}
