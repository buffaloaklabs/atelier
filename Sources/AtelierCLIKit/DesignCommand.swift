import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation

/// `atelier design`: one layout from one model, on the direct path or the intent path, scored and printed.
public struct DesignCommand: AsyncParsableCommand, Sendable {
    public static let configuration = CommandConfiguration(
        commandName: "design",
        abstract: "Ask a model for one layout of a room and print its rule report.",
        discussion: """
            The call is counted in the budget ledger. With --path intent the model states a design intent in the \
            relation vocabulary and the solver places it; the command prints the intent's relations, what the \
            conversion dropped, the solver's result and the best layout's report.

            The prompt carries the design playbook's selection for the brief's room type unless --playbook off, and \
            the design profile the brief names. --profile asks for one layout per profile named, and --profiles all \
            for one under each shipped profile and one under none; each is a call of its own, counted \
            in the ledger, and with --output or --plan each layout goes into that directory as <profile-id>.json or \
            none.json (.svg for a plan). The report of a layout made under a profile carries its deferrals and its \
            fit to the profile.

            --appearance adds the room's recorded finishes, those of cabinets and other built-ins included, and its \
            window coverings to the prompt, in words. --finishes asks for wall and floor finishes too, stored as the \
            layout's proposal, and turns --appearance on. With --images, a house's images folder, an image on the \
            floor, a wall or a built-in is described with its main color; a note is printed for each image that \
            cannot be read.

            Exits 0 when every layout is valid, 1 when a hard rule fails or the model gave no usable layout, 2 on a \
            usage or load error, and 3 when the budget is spent.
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

    @Option(help: "The model's name, such as claude-code:claude-opus-5-5.")
    var model: String

    @Option(help: "Write the layout JSON here; with --profile or --profiles, a directory for one file per profile.")
    var output: String?

    @Option(
        help: """
            Write the plan, with the rule report drawn on it, as SVG here; with --profile or --profiles, a directory \
            for one file per profile.
            """)
    var plan: String?

    @Option(
        name: .customLong("profile"),
        help: ArgumentHelp("A design profile to design under, one call each; repeatable.", valueName: "id"))
    var profileIDs: [String] = []

    @Option(
        name: .customLong("profiles"),
        help: ArgumentHelp(
            "'all': one call under each shipped profile and one under none.", valueName: "all"))
    var allProfiles: String?

    @Option(help: ArgumentHelp("Whether the prompt carries the design playbook.", valueName: "on|off"))
    var playbook: PlaybookSwitch = .on

    @Flag(help: "Do not attach the plan image to the prompt.")
    var noImage = false

    @Flag(help: "Ask the model to propose window coverings for the room's windows and glazed doors.")
    var coverings = false

    @Flag(
        help: """
            Tell the model what the room looks like, in words: the recorded finishes of its floor, walls, built-ins \
            and window coverings.
            """)
    var appearance = false

    @Flag(help: "Ask the model to propose wall and floor finishes; turns --appearance on.")
    var finishes = false

    @Option(
        help: ArgumentHelp(
            "A house's images folder, for --appearance to say the main color of an image on the floor, a wall or a "
                + "built-in.",
            valueName: "dir"))
    var images: String?

    @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
    var cap: Int?

    @Option(
        help: """
            How the layout is made: direct (the model places every item) or intent (the model states a design intent \
            and the solver places it).
            """)
    var path: EvalPath = .direct

    @Option(help: "With --path intent, the solver's evaluation budget; defaults to the solver's.")
    var budget: Int?

    public init() {}

    /// `--playbook on` or `--playbook off`.
    enum PlaybookSwitch: String, ExpressibleByArgument, CaseIterable, Sendable {
        case on
        case off
    }

    public func validate() throws {
        if let budget, budget < 1 { throw ArgumentParser.ValidationError("--budget must be at least 1.") }
        if budget != nil && path != .intent { throw ArgumentParser.ValidationError("--budget needs --path intent.") }
        if let allProfiles, allProfiles != "all" {
            throw ArgumentParser.ValidationError("--profiles takes 'all', not '\(allProfiles)'.")
        }
        if allProfiles != nil && !profileIDs.isEmpty {
            throw ArgumentParser.ValidationError("Give --profile or --profiles all, not both.")
        }
        if Set(profileIDs).count != profileIDs.count {
            throw ArgumentParser.ValidationError("--profile names a profile more than once.")
        }
        if images != nil && !describesAppearance {
            throw ArgumentParser.ValidationError("--images needs --appearance or --finishes.")
        }
        if playbook == .off && (allProfiles != nil || !profileIDs.isEmpty) {
            throw ArgumentParser.ValidationError("A profile is read from the playbook, so it needs --playbook on.")
        }
    }

    /// Whether the command makes one layout per profile, writing `--output` and `--plan` as directories.
    private var perProfile: Bool { allProfiles != nil || !profileIDs.isEmpty }

    /// Whether the prompt describes the room: `--finishes` asks for it too, since a designer should see what it would
    /// change (decision 1268).
    private var describesAppearance: Bool { appearance || finishes }

    public func run() async throws {
        try await Interrupt.cancelingOnSignal { try await run(console: .standard) }
    }

    func run(console: Console) async throws {
        let environment = CommandEnvironment.current
        let loadedRoom: Room
        do {
            loadedRoom = try InputLoader(fixturesRoot: environment.fixturesRoot).room(room)
        } catch {
            console.error(error.description)
            throw ExitCode(2)
        }
        let designBrief = try loadBrief(for: loadedRoom)
        let loadedPlaybook = try loadPlaybook(environment, console: console)
        let runs = try profileRuns(brief: designBrief, playbook: loadedPlaybook, environment, console: console)
        let descriptor = try environment.descriptor(model)
        let ledger = try environment.ledger(cap: cap)
        var notes: AppearanceNotes?
        if describesAppearance {
            let colors = AppearanceImages.colors(
                of: AppearanceNotes.images(room: loadedRoom, layout: nil), in: images, console: console)
            notes = AppearanceNotes.make(room: loadedRoom, layout: nil, images: colors)
        }
        if path == .intent,
            let warning = EvalRunner.debugSolverWarning(
                instead: "`swift run --configuration release atelier design …`")
        {
            console.error(warning)
        }
        var allValid = true
        for (index, profileID) in runs.enumerated() {
            // An interrupt during one call ends the command before the next is reserved, as `EvalRunner` does.
            if Task.isCancelled {
                console.error("Interrupted; \(runs.count - index) of \(runs.count) calls not made.")
                throw ExitCode(130)
            }
            if perProfile {
                if index > 0 { console.output("") }
                let title = profileID.flatMap { loadedPlaybook?.profile(id: $0)?.title }
                console.output("== \(profileID.map { "\($0) (\(title ?? $0))" } ?? "no profile") ==")
            }
            var brief = designBrief
            brief.profileID = profileID
            if let loadedPlaybook {
                let selection = PlaybookSection.selection(
                    for: brief, playbook: loadedPlaybook, forIntent: path == .intent,
                    includeCoveringGuidance: coverings)
                if let omitted = selection.omittedPersonal {
                    console.output(
                        "Playbook: the personal profile '\(omitted.id)' was left out of the prompt; it does not fit "
                            + "the playbook's budget of \(PlaybookSelection.defaultBudgetTokens) tokens.")
                } else if selection.personalEntriesLeftOut > 0, let personal = selection.personal {
                    console.output(
                        "Playbook: \(selection.personalEntriesLeftOut) of the personal profile '\(personal.id)''s "
                            + "entries were left out of the prompt to fit the playbook's budget of "
                            + "\(PlaybookSelection.defaultBudgetTokens) tokens.")
                }
            }
            let destination = Destination(
                output: output.map { perProfile ? Self.file(in: $0, profileID: profileID, extension: "json") : $0 },
                plan: plan.map { perProfile ? Self.file(in: $0, profileID: profileID, extension: "svg") : $0 })
            let valid: Bool
            if path == .intent {
                valid = try await runIntent(
                    console: console, room: loadedRoom, brief: brief, playbook: loadedPlaybook,
                    notes: notes, descriptor: descriptor, ledger: ledger, destination: destination)
            } else {
                valid = try await runDirect(
                    console: console, room: loadedRoom, brief: brief, playbook: loadedPlaybook,
                    notes: notes, descriptor: descriptor, ledger: ledger, destination: destination)
            }
            allValid = allValid && valid
        }
        if !allValid { throw ExitCode.failure }
    }

    /// Where one layout and its plan are written.
    private struct Destination {
        var output: String?
        var plan: String?
    }

    /// `<directory>/<profile-id>.<extension>`, or `<directory>/none.<extension>` with no profile.
    static func file(in directory: String, profileID: String?, extension pathExtension: String) -> String {
        URL(fileURLWithPath: directory).appendingPathComponent("\(profileID ?? "none").\(pathExtension)").path
    }

    /// The playbook with the owner's override and personal profile, or `nil` with `--playbook off`; exit 2 when it
    /// cannot be loaded.
    private func loadPlaybook(_ environment: CommandEnvironment, console: Console) throws -> Playbook? {
        guard playbook == .on else { return nil }
        do throws(PlaybookError) {
            return try PlaybookCommand.load(environment.variables)
        } catch {
            console.error("\(error.description) (--playbook off designs without it)")
            throw ExitCode(2)
        }
    }

    /// The profile each call designs under, in order: those `--profile` names; with `--profiles all`, the shipped
    /// profiles in their order, then none; otherwise the brief's own, which may be none. Exit 2 when one is not loaded.
    private func profileRuns(
        brief: DesignBrief, playbook: Playbook?, _ environment: CommandEnvironment, console: Console
    ) throws -> [String?] {
        let runs: [String?]
        if allProfiles != nil {
            runs = try Self.shippedProfileIDs(environment, console: console).map { $0 } + [nil]
        } else if !profileIDs.isEmpty {
            runs = profileIDs
        } else {
            runs = [brief.profileID]
        }
        for case let id? in runs where playbook?.profile(id: id) == nil {
            if let playbook {
                let known = playbook.profiles.map(\.id).joined(separator: ", ")
                console.error("No profile with ID '\(id)'; the profiles are \(known).")
            } else {
                console.error("The brief names profile '\(id)', which needs --playbook on.")
            }
            throw ExitCode(2)
        }
        return runs
    }

    /// The IDs of the shipped playbook's profiles, read without the override, in file-name order; exit 2 when the
    /// shipped playbook cannot be read.
    static func shippedProfileIDs(_ environment: CommandEnvironment, console: Console) throws -> [String] {
        do throws(PlaybookError) {
            guard let shipped = Playbook.locateShipped(environment: environment.variables) else {
                throw .unreadable(
                    path: "Playbook/",
                    message: "no Playbook/ directory found; set ATELIER_PLAYBOOK_DIR or run in the repo")
            }
            return try Playbook.load(from: shipped).profiles.map(\.id)
        } catch {
            console.error(error.description)
            throw ExitCode(2)
        }
    }

    /// The direct path: one counted call for a layout, the conversion's issues, and the layout's report. Returns
    /// whether a valid layout came back; throws only when the budget is spent or a file cannot be written.
    private func runDirect(
        console: Console, room: Room, brief: DesignBrief, playbook: Playbook?, notes: AppearanceNotes?,
        descriptor: ModelDescriptor, ledger: BudgetLedger, destination: Destination
    ) async throws -> Bool {
        var generator = try DirectLayoutGenerator(
            descriptor: descriptor, attachPlanImage: !noImage, planImages: RenderedPlanImages(), playbook: playbook,
            coverings: coverings, finishes: finishes)
        generator.appearance = notes
        let reservation: BudgetLedger.Reservation
        do {
            reservation = try await ledger.reserve(model: model, billing: descriptor.billing)
        } catch let error as BudgetError {
            console.error(error.description)
            throw ExitCode(3)
        }
        let result = await generator.generate(room: room, brief: brief)
        if result.record.failure?.beforeModelCall == true {
            await ledger.release(reservation)
        } else {
            await ledger.settle(reservation, succeeded: result.record.failure == nil)
        }
        let record = result.record
        console.output(
            "\(model): \(String(format: "%.1f", record.latencySeconds)) s, \(record.inputTokens) tokens in, "
                + "\(record.outputTokens) out.")
        for issue in record.issues {
            console.output("Conversion: \(issue)")
        }
        guard let layout = result.layout, let report = result.report else {
            let failure = record.failure
            console.error(
                "No usable layout (\(failure?.kind.rawValue ?? "answer")): \(failure?.message ?? "unknown failure")")
            if !record.rawJSON.isEmpty { console.error("Raw answer: \(record.rawJSON)") }
            return false
        }
        return try finish(
            console: console, room: room, layout: layout, report: report, playbook: playbook,
            profileID: brief.profileID,
            destination: destination)
    }

    /// Writes the layout and the plan when asked, prints the report and, under a profile or with one layout per
    /// profile, the layout's fit; returns whether the layout is valid.
    private func finish(
        console: Console, room: Room, layout: Layout, report: RuleReport, playbook: Playbook?, profileID: String?,
        destination: Destination
    ) throws -> Bool {
        if let output = destination.output {
            try write(try ContractCoding.encoder.encode(layout), to: output)
            console.output("Wrote \(output)")
        }
        if let plan = destination.plan {
            try write(Data(RenderedPlanSVG().svg(room: room, layout: layout, report: report).utf8), to: plan)
            console.output("Wrote \(plan)")
        }
        if finishes {
            for line in Self.proposedFinishLines(layout, room: room) { console.output(line) }
        }
        console.output(ReportFormatter.text(report, room: room, layout: layout, verbose: false))
        if profileID != nil || perProfile, let prepared = try? PreparedRoom(room) {
            let profile = profileID.flatMap { playbook?.profile(id: $0) }
            let fit = ProfileFit.measure(layout, in: prepared, profile: profile)
            console.output(ProfilesCommand.Fit.table(fit, profile: profile))
        }
        return report.isValid
    }

    /// The wall and floor finishes `layout` proposes, in the words a prompt would give them, or that it proposes none.
    static func proposedFinishLines(_ layout: Layout, room: Room) -> [String] {
        // Without the room's own finishes, only the layout's are left to describe.
        var bare = room
        bare.surfaces = nil
        let lines = AppearanceNotes.make(room: bare, layout: layout).lines
            .filter { $0.group == .floor || $0.group == .walls }.map(\.text)
        return lines.isEmpty ? ["No wall or floor finishes proposed."] : lines
    }

    /// The intent path: one counted call for an intent, the conversion's issues and drops, the intent's relations,
    /// the solver's result (under the brief's profile), and the best layout's report. Returns whether a valid layout
    /// came back; throws only when the budget is spent or a file cannot be written.
    private func runIntent(
        console: Console, room: Room, brief: DesignBrief, playbook: Playbook?, notes: AppearanceNotes?,
        descriptor: ModelDescriptor, ledger: BudgetLedger, destination: Destination
    ) async throws -> Bool {
        var generator = try IntentGenerator(
            descriptor: descriptor, attachPlanImage: !noImage, planImages: RenderedPlanImages(), playbook: playbook,
            coverings: coverings, finishes: finishes)
        generator.appearance = notes
        let reservation: BudgetLedger.Reservation
        do {
            reservation = try await ledger.reserve(model: model, billing: descriptor.billing)
        } catch let error as BudgetError {
            console.error(error.description)
            throw ExitCode(3)
        }
        let generated = await generator.generate(room: room, brief: brief)
        if generated.record.failure?.beforeModelCall == true {
            await ledger.release(reservation)
        } else {
            await ledger.settle(reservation, succeeded: generated.record.failure == nil)
        }
        let record = generated.record
        console.output(
            "\(model): \(String(format: "%.1f", record.latencySeconds)) s, \(record.inputTokens) tokens in, "
                + "\(record.outputTokens) out.")
        for issue in record.issues {
            console.output("Conversion: \(issue)")
        }
        if !generated.droppedItemIDs.isEmpty {
            console.output("Dropped items: \(generated.droppedItemIDs.joined(separator: ", "))")
        }
        if !generated.droppedRelations.isEmpty {
            console.output("Dropped relations: \(generated.droppedRelations.map(String.init).joined(separator: ", "))")
        }
        guard let intent = generated.intent else {
            let failure = record.failure
            console.error(
                "No usable intent (\(failure?.kind.rawValue ?? "answer")): \(failure?.message ?? "unknown failure")")
            if !record.rawJSON.isEmpty { console.error("Raw answer: \(record.rawJSON)") }
            return false
        }
        console.output(
            "Intent: \(intent.zones.count) zones, \(intent.items.count) items, \(intent.relationships.count) "
                + "relations.")
        for (index, relation) in intent.relationships.enumerated() {
            console.output("Relation \(index): \(Self.describe(relation))")
        }
        var options = SolverOptions()
        if let budget { options.evaluationBudget = budget }
        let solved = await generated.solved(room: room, options: options)
        if let output = solved.output {
            for line in SolveCommand.lines(output, seconds: solved.generated.record.solverSeconds ?? 0) {
                console.output(line)
            }
        }
        guard let layout = solved.generated.layout, let report = solved.generated.report else {
            let failure = solved.generated.record.failure
            console.error(
                "No usable layout (\(failure?.kind.rawValue ?? "answer")): \(failure?.message ?? "unknown failure")")
            return false
        }
        return try finish(
            console: console, room: room, layout: layout, report: report, playbook: playbook,
            profileID: brief.profileID,
            destination: destination)
    }

    /// A relation in one line: its kind, then its fields as the intent file writes them.
    static func describe(_ relation: Relationship) -> String {
        guard let data = try? ContractCoding.encoder.encode(relation),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return relation.tag.rawValue }
        let fields = object.filter { $0.key != "type" }.sorted { $0.key < $1.key }.map { key, value in
            let text =
                (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]))
                .map { String(decoding: $0, as: UTF8.self) } ?? "\(value)"
            return "\(key) \(text)"
        }
        return ([relation.tag.rawValue] + fields).joined(separator: ", ")
    }

    /// The brief from `--brief`: a `DesignBrief` JSON file, a text file, or the argument's own text.
    private func loadBrief(for room: Room) throws -> DesignBrief {
        try Self.loadBrief(brief, for: room)
    }

    /// The brief `brief` names: a `DesignBrief` JSON file, a text file, or the argument's own text, which gets the
    /// room's type and no required zones or kinds.
    static func loadBrief(_ brief: String, for room: Room) throws -> DesignBrief {
        guard FileManager.default.fileExists(atPath: brief) else {
            return DesignBrief(
                text: brief, roomType: room.roomType, requiredZones: [], requiredKinds: [], keptItems: [])
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: brief))
        if let decoded = try? ContractCoding.decoder.decode(DesignBrief.self, from: data) { return decoded }
        guard let text = String(data: data, encoding: .utf8) else {
            throw ArgumentParser.ValidationError("The brief file \(brief) is neither a DesignBrief nor UTF-8 text.")
        }
        return DesignBrief(
            text: text.trimmingCharacters(in: .whitespacesAndNewlines), roomType: room.roomType, requiredZones: [],
            requiredKinds: [], keptItems: [])
    }

    private func write(_ data: Data, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
