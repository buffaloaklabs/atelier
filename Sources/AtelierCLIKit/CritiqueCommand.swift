import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation

/// `atelier critique`: a critic model reviews candidate layouts, revises them through the validator, and chooses one.
public struct CritiqueCommand: AsyncParsableCommand, Sendable {
    public static let configuration = CommandConfiguration(
        commandName: "critique",
        abstract: "Have a critic model review candidate layouts, revise them through the validator, and choose one.",
        discussion: """
            Each candidate is reviewed in turn, one call each, and its revisions (move, rotate or remove an item, \
            never a locked one) are applied, repaired and measured; a revised layout replaces its candidate only \
            when it is valid and keeps 95% of the candidate's score without deferrals. A candidate is reviewed \
            again, up to --rounds rounds in all, while its last review proposed revisions. Then one call chooses \
            among the candidates. Every call is counted in the budget ledger, and the command prints each round's \
            reviews and refusals, the comparison table and the choice. With --critic-adds a revision may also add \
            an item, naming its kind and zone; the design rules choose its size and place.

            A candidate's ID is its file's name without .json (and .layout); a variant name is its own ID. A \
            candidate is judged under the profile --profile-of names for it, else the profile its provenance names, \
            else none.

            --appearance adds the room's recorded finishes, those of cabinets and other built-ins included, and its \
            window coverings to every prompt, in words; a candidate's own reviews describe the room with what that \
            candidate proposes. With --images, a house's images folder, an image on the floor, a wall or a built-in \
            is described with its main color; a note is printed for each image that cannot be read.

            Exits 0 with a choice; 1 without one (a failed or unknown choice, or the model's usage limit); 2 on a \
            usage or load error, before any call; 3 when the budget is spent before the choice; and 130 on an \
            interrupt.
            """
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Option(
        help: """
            The brief: a DesignBrief JSON file, a text file, or the text itself. Text gets the room's type and no \
            required zones or kinds.
            """)
    var brief: String

    @Option(help: "The critic's name, such as claude-code:claude-opus-5-5.")
    var model: String

    @Option(
        name: .customLong("profile-of"),
        help: ArgumentHelp(
            "The profile a candidate was made under, as <layout.json>=<profile id>; repeatable.",
            valueName: "layout=id"))
    var profileOf: [String] = []

    @Option(help: "The most rounds of reviews, from 1 to 3.")
    var rounds: Int = CritiqueLoop.roundLimit

    @Option(help: "Write the chosen layout JSON here.")
    var output: String?

    @Flag(help: "Do not attach each candidate's plan image to its review.")
    var noImage = false

    @Flag(help: "Let the critic also add an item by kind and zone, placed where the design rules find room.")
    var criticAdds = false

    @Flag(
        help: """
            Tell the critic what the room looks like, in words: the recorded finishes, built-ins' included, and \
            window coverings, with what each candidate proposes in its own reviews.
            """)
    var appearance = false

    @Option(
        help: ArgumentHelp(
            "A house's images folder, for --appearance to say the main color of an image on the floor, a wall or a "
                + "built-in.",
            valueName: "dir"))
    var images: String?

    @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
    var cap: Int?

    @Argument(help: "The candidate layouts: JSON files, or variant names of a fixture room.")
    var layouts: [String] = []

    public init() {}

    public func validate() throws {
        guard (1...CritiqueLoop.roundLimit).contains(rounds) else {
            throw ArgumentParser.ValidationError("--rounds must be from 1 to \(CritiqueLoop.roundLimit).")
        }
        guard !layouts.isEmpty else { throw ArgumentParser.ValidationError("Give at least one candidate layout.") }
        if images != nil && !appearance { throw ArgumentParser.ValidationError("--images needs --appearance.") }
        for pair in profileOf {
            guard let (layout, id) = Self.split(pair) else {
                throw ArgumentParser.ValidationError("--profile-of takes <layout.json>=<profile id>, not '\(pair)'.")
            }
            guard layouts.contains(layout) else {
                throw ArgumentParser.ValidationError(
                    "--profile-of names '\(layout)', which is not one of the candidate layouts.")
            }
            guard !id.isEmpty else { throw ArgumentParser.ValidationError("--profile-of '\(pair)' names no profile.") }
        }
        let named = profileOf.compactMap { Self.split($0)?.layout }
        if Set(named).count != named.count {
            throw ArgumentParser.ValidationError("--profile-of names a layout more than once.")
        }
    }

    /// `<layout>=<id>` split at its last `=`.
    static func split(_ pair: String) -> (layout: String, id: String)? {
        guard let equals = pair.lastIndex(of: "=") else { return nil }
        return (String(pair[..<equals]), String(pair[pair.index(after: equals)...]))
    }

    /// A candidate's ID: the file's name without `.json` and `.layout`, or a variant's name; `-2`, `-3`, … for a name
    /// already taken.
    static func candidateIDs(_ arguments: [String]) -> [String] {
        var taken: Set<String> = []
        return arguments.map { argument in
            var name = URL(fileURLWithPath: argument).lastPathComponent
            for suffix in [".json", ".layout"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
            var id = name
            var number = 2
            while taken.contains(id) {
                id = "\(name)-\(number)"
                number += 1
            }
            taken.insert(id)
            return id
        }
    }

    public func run() async throws {
        try await Interrupt.cancelingOnSignal { try await run(console: .standard) }
    }

    func run(console: Console) async throws {
        let environment = CommandEnvironment.current
        let loader = InputLoader(fixturesRoot: environment.fixturesRoot)
        let prepared: PreparedRoom
        var candidates: [CritiqueCandidate]
        let playbook: Playbook
        let designBrief: DesignBrief
        do {
            let loadedRoom = try loader.room(room)
            prepared = try PreparedRoom(loadedRoom)
            designBrief = try DesignCommand.loadBrief(brief, for: loadedRoom)
            playbook = try PlaybookCommand.load(environment.variables)
            candidates = try loadCandidates(loader: loader, room: loadedRoom, playbook: playbook)
        } catch let error as LoadError {
            console.error(error.description)
            throw ExitCode(2)
        } catch let error as PlaybookError {
            console.error(error.description)
            throw ExitCode(2)
        } catch let error as ArgumentParser.ValidationError {
            console.error(error.message)
            throw ExitCode(2)
        } catch {
            console.error("\(error)")
            throw ExitCode(2)
        }
        let descriptor = try environment.descriptor(model)
        let ledger = try environment.ledger(cap: cap)
        var loop = try CritiqueLoop(
            descriptor: descriptor, attachPlanImages: !noImage, planImages: RenderedPlanImages(),
            maximumRounds: rounds, accounting: .counted(in: ledger))
        if criticAdds { loop.addPlacer = Self.addPlacer }
        if appearance {
            let room = prepared.room
            // Each review describes the room as its candidate would have it, and the choice as it is (decision 1265).
            let layouts: [Layout?] = [nil] + candidates.map(\.layout)
            let colors = AppearanceImages.colors(
                of: layouts.flatMap { AppearanceNotes.images(room: room, layout: $0) }, in: images, console: console)
            loop.appearance = AppearanceNotes.make(room: room, layout: nil, images: colors)
            for index in candidates.indices {
                candidates[index].appearance = AppearanceNotes.make(
                    room: room, layout: candidates[index].layout, images: colors)
            }
        }

        let outcome = await loop.run(
            room: prepared, brief: designBrief, candidates: candidates, playbook: playbook)
        for line in Self.lines(outcome) { console.output(line) }
        if let stopped = outcome.stopped { console.error(stopped) }
        if Task.isCancelled || outcome.stopReason == .interrupted { throw ExitCode(130) }
        if outcome.stopReason == .accountingRefused { throw ExitCode(3) }
        guard let chosen = outcome.chosen else {
            if let failure = outcome.records.last(where: { $0.path == "critique-choice" })?.failure {
                console.error("No choice (\(failure.kind.rawValue)): \(failure.message)")
            }
            throw ExitCode.failure
        }
        if let output {
            let url = URL(fileURLWithPath: output)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(chosen).write(to: url, options: .atomic)
            console.output("Wrote \(output)")
        }
    }

    /// Add to Room's placer, which `--critic-adds` gives the critic here and in `eval critique` (decision 1217).
    static let addPlacer = ClosureCriticAddPlacer {
        CriticAddPlacer().place(kind: $0, zoneID: $1, in: $2, room: $3, profile: $4)
    }

    /// Each candidate, validated in `room`, with the profile `--profile-of` names for it, else the one its provenance
    /// names, else none; a load error for a layout that does not load or a profile the playbook does not hold.
    private func loadCandidates(loader: InputLoader, room: Room, playbook: Playbook) throws -> [CritiqueCandidate] {
        let named = Dictionary(uniqueKeysWithValues: profileOf.compactMap(Self.split))
        return try zip(layouts, Self.candidateIDs(layouts)).map { argument, id in
            let layout = try loader.layout(argument, roomArgument: self.room, room: room)
            let profileID = named[argument] ?? layout.provenance.profileID
            var profile: DesignProfile?
            if let profileID {
                guard let found = playbook.profile(id: profileID) else {
                    let known = playbook.profiles.map(\.id).joined(separator: ", ")
                    throw LoadError("No profile with ID '\(profileID)' for \(argument); the profiles are \(known).")
                }
                profile = found
            }
            return CritiqueCandidate(id: id, layout: layout, profile: profile)
        }
    }

    /// The rounds, each review with what it proposed and what became of it, the comparison table as the loop left the
    /// candidates, and the choice.
    static func lines(_ outcome: CritiqueOutcome) -> [String] {
        var lines: [String] = []
        for round in outcome.rounds {
            lines.append("Round \(round.number):")
            for review in round.reviews {
                if let failure = review.failure {
                    lines.append("  \(review.candidateID): no review (\(failure.kind.rawValue)): \(failure.message)")
                    continue
                }
                let verdict = review.keep ? "keep" : "revise"
                var line =
                    "  \(review.candidateID): \(verdict), \(review.proposed) proposed, "
                    + "\(review.applied.count) applied, \(review.refused.count) refused"
                if let after = review.softScoreAfter {
                    line += String(format: "; plain %.2f → %.2f", review.softScoreBefore, after)
                    line += review.revisionKept ? ", kept" : ", not kept"
                }
                lines.append(line)
                lines.append("    \(review.rationale)")
                for refused in review.refused {
                    lines.append("    refused \(refused.reason.rawValue): \(refused.message)")
                }
                for issue in review.issues {
                    lines.append("    issue \(issue)")
                }
                if let rejection = review.repairRejection {
                    lines.append("    repair rejected it: \(rejection)")
                }
                if let sentence = review.worsenedIgnoreSentence { lines.append("    \(sentence)") }
            }
        }
        if !outcome.comparison.isEmpty {
            lines.append("")
            lines += outcome.comparison.split(separator: "\n").map(String.init)
        }
        let calls = outcome.records.reduce(0.0) { $0 + $1.latencySeconds }
        lines.append("")
        lines.append("\(outcome.calls) calls, \(String(format: "%.1f", calls)) s.")
        if let id = outcome.chosenID {
            lines.append("Chose \(id): \(outcome.rationale ?? "")")
        } else {
            lines.append("Chose nothing.")
        }
        return lines
    }
}
