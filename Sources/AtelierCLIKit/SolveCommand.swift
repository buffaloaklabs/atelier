import ArgumentParser
import AtelierCore
import AtelierEvals
import Foundation

/// `atelier solve`: places a design intent's items in a room by search and prints the best layouts.
public struct SolveCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "solve",
        abstract: "Place a design intent's items in a room, and print the best valid layouts.",
        discussion:
            "Prints one line per layout returned (soft score, preferences met, optional items dropped, whether repair "
            + "moved anything, items stepped off a reading that jumps), then the evaluations used and the time, and what could not be placed. With --output, "
            + "writes layout-1.json, layout-1.report.json and so on; with --plans, an SVG plan beside each. With "
            + "--profile (repeatable) or --profiles all (every loaded profile, then no profile), one solve per "
            + "profile, each table with a profile column and each layout's fit share, and each solve's files in "
            + "<output>/<profile-id>/ or <output>/none/. Exits 0 when at least one layout is returned (for every "
            + "solve), 1 when none is, and 2 on a usage or load error, an unknown profile among them."
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Option(
        help: ArgumentHelp(
            "A design intent: a fixture intent, such as living-rect--family-movie-nights, whose eval case gives the "
                + "kept items, or a path to an intent JSON file."))
    var intent: String

    @Option(help: "A layout JSON file whose items are kept where they stand, in place of a fixture intent's.")
    var keep: String?

    @Option(help: "The seed for every random choice; the same seed gives the same layouts.")
    var seed: UInt64 = 1

    @Option(help: "How many layouts to return, at most.")
    var count: Int = SolverOptions().count

    @Option(help: "How many evaluations run at once; 0 for the processor count. The layouts never depend on it.")
    var workers: Int = 0

    @Option(help: "The most rule evaluations the search may make.")
    var budget: Int = SolverOptions().evaluationBudget

    @Option(help: "Write the layouts and their reports to this directory.")
    var output: String?

    @Flag(help: "Also write an SVG plan of each layout, with its report, to the output directory.")
    var plans = false

    @Option(
        name: .customLong("profile"),
        help: ArgumentHelp("A design profile to solve within; repeatable, one solve each.", valueName: "id"))
    var profileIDs: [String] = []

    @Option(
        name: .customLong("profiles"),
        help: ArgumentHelp("'all': one solve per loaded profile, then one with no profile.", valueName: "all"))
    var allProfiles: String?

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, intent, keep, seed, count, workers, budget, output, plans, profileIDs, allProfiles
    }

    public func validate() throws {
        guard count >= 1 else { throw ValidationError("--count must be at least 1.") }
        guard workers >= 0 else { throw ValidationError("--workers must be 0 or more.") }
        guard budget >= 1 else { throw ValidationError("--budget must be at least 1.") }
        if plans && output == nil { throw ValidationError("--plans needs --output.") }
        if let allProfiles, allProfiles != "all" {
            throw ValidationError("--profiles takes 'all', not '\(allProfiles)'.")
        }
    }

    /// The profiles to solve within, in order, `nil` for none: with neither option, one solve with no profile; with
    /// `--profiles all`, every loaded profile and then none; then each `--profile` not already listed. Exits 2 when the
    /// playbook cannot be loaded or a profile is unknown.
    static func profiles(
        ids: [String], all: Bool, variables: [String: String], errors: inout some TextOutputStream
    ) throws -> [DesignProfile?] {
        guard all || !ids.isEmpty else { return [nil] }
        let playbook: Playbook
        do throws(PlaybookError) {
            playbook = try PlaybookCommand.load(variables)
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
        var profiles: [DesignProfile?] = all ? playbook.profiles + [nil] : []
        for id in ids where !profiles.contains(where: { $0?.id == id }) {
            guard let found = playbook.profile(id: id) else {
                let known = playbook.profiles.map(\.id).joined(separator: ", ")
                print("No profile with ID '\(id)'; the profiles are \(known).", to: &errors)
                throw ExitCode(2)
            }
            profiles.append(found)
        }
        return profiles
    }

    public func run() async throws {
        var output = StandardOutput()
        var errors = StandardError()
        try await run(output: &output, errors: &errors)
    }

    /// Runs the command, writing the table to `output` and problems to `errors`.
    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) async throws {
        let loader = InputLoader(fixturesRoot: fixturesRoot)
        let loadedRoom: Room
        let prepared: PreparedRoom
        let loadedIntent: DesignIntent
        let kept: [PlacedItem]
        do {
            loadedRoom = try loader.room(room)
            prepared = try PreparedRoom(loadedRoom)
            (loadedIntent, kept) = try loadIntent(loader: loader, room: loadedRoom)
        } catch let error as LoadError {
            print(error.description, to: &errors)
            throw ExitCode(2)
        } catch {
            print(String(describing: error), to: &errors)
            throw ExitCode(2)
        }
        let byProfile = !profileIDs.isEmpty || allProfiles != nil
        let profiles = try Self.profiles(
            ids: profileIDs, all: allProfiles != nil, variables: CommandEnvironment.current.variables, errors: &errors)
        var empty = false
        let labelWidth = profiles.map { ($0?.id ?? "none").count }.max() ?? 0
        for (index, profile) in profiles.enumerated() {
            if index > 0 { print("", to: &standardOutput) }
            let label = byProfile ? (profile?.id ?? "none") : nil
            let returned = try await solve(
                prepared: prepared, intent: loadedIntent, kept: kept, profile: profile, label: label,
                labelWidth: labelWidth, output: &standardOutput)
            if !returned { empty = true }
        }
        if empty { throw ExitCode.failure }
    }

    /// One solve within `profile`, printed to `standardOutput` (with a profile column `labelWidth` wide when `label` is
    /// given, and its files in `<output>/<label>/`); whether it returned a layout.
    private func solve(
        prepared: PreparedRoom, intent loadedIntent: DesignIntent, kept: [PlacedItem], profile: DesignProfile?,
        label: String?, labelWidth: Int, output standardOutput: inout some TextOutputStream
    ) async throws -> Bool {
        let input = SolverInput(
            room: prepared, intent: loadedIntent, keptItems: kept, seed: seed, createdAt: Date(),
            options: SolverOptions(count: count, evaluationBudget: budget, workers: workers), profile: profile)
        let clock = ContinuousClock()
        let start = clock.now
        let result = await LayoutSolver.solve(input)
        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18
        for line in Self.lines(result, seconds: seconds, profile: label, profileWidth: labelWidth) {
            print(line, to: &standardOutput)
        }
        if let output = self.output, !result.layouts.isEmpty {
            var base = URL(fileURLWithPath: output)
            if let label { base.appendPathComponent(label) }
            let directory = base.path
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            for (index, scored) in result.layouts.enumerated() {
                let name = "layout-\(index + 1)"
                try ContractCoding.encoder.encode(scored.layout).write(
                    to: base.appendingPathComponent("\(name).json"), options: .atomic)
                try ContractCoding.encoder.encode(scored.report).write(
                    to: base.appendingPathComponent("\(name).report.json"), options: .atomic)
                if plans {
                    let scene = PlanSceneBuilder.build(
                        room: prepared.room, layout: scored.layout, report: scored.report, options: PlanOptions())
                    try Data(SVGPlanWriter.svg(scene).utf8).write(
                        to: base.appendingPathComponent("\(name).svg"), options: .atomic)
                }
            }
            print(
                "Wrote \(result.layouts.count) layout\(result.layouts.count == 1 ? "" : "s") to \(directory)",
                to: &standardOutput)
        }
        return !result.layouts.isEmpty
    }

    /// The intent and the kept items: a file's intent keeps nothing unless `--keep`; a fixture intent keeps its eval
    /// case's kept items unless `--keep`. The intent must validate against the room and the kept items.
    private func loadIntent(loader: InputLoader, room: Room) throws -> (DesignIntent, [PlacedItem]) {
        var kept: [PlacedItem] = []
        let loaded: DesignIntent
        if InputLoader.isPath(intent) {
            guard let data = FileManager.default.contents(atPath: intent) else {
                throw LoadError("No file at \(intent).")
            }
            do {
                loaded = try ContractCoding.decoder.decode(DesignIntent.self, from: data)
            } catch {
                throw LoadError("\(intent) could not be decoded: \(error)")
            }
        } else {
            let catalog = try loader.catalog()
            do {
                loaded = try catalog.intent(intent)
            } catch {
                throw LoadError(error.description)
            }
            let caseURL = catalog.root.deletingLastPathComponent().appendingPathComponent(
                "Evals/cases/\(intent).case.json")
            if let data = FileManager.default.contents(atPath: caseURL.path) {
                do {
                    kept = try ContractCoding.decoder.decode(EvalCase.self, from: data).brief.keptItems
                } catch {
                    throw LoadError("\(caseURL.path) could not be decoded: \(error)")
                }
            }
        }
        if let keep {
            kept = try loader.layout(keep, roomArgument: self.room, room: room).items
        }
        do {
            return (try loaded.validated(in: room, keptItems: kept), kept)
        } catch {
            throw LoadError("Intent \(intent) is invalid, \(error)")
        }
    }

    /// The table of layouts and what could not be done, for a person. With `profile`, the label of the solve's profile
    /// (its ID, or `none`), each row starts with it, padded to `profileWidth` so several solves' tables line up, and
    /// gives the layout's fit share: the profile's targets met, of those measured, or `-` with no profile.
    static func lines(_ result: SolverOutput, seconds: Double, profile: String? = nil, profileWidth: Int = 0)
        -> [String]
    {
        var lines: [String] = []
        if let problem = result.roomProblem { lines.append(problem) }
        if !result.layouts.isEmpty {
            let width = max(7, profileWidth, profile?.count ?? 0)
            lines.append(
                (profile == nil ? "" : "profile".padding(toLength: width, withPad: " ", startingAt: 0) + "  ")
                    + "#  soft  "
                    + (profile == nil ? "" : "fit         ") + "preferences  dropped  repaired  stepped")
            for (index, scored) in result.layouts.enumerated() {
                func list(_ ids: [String]) -> String { ids.isEmpty ? "-" : ids.joined(separator: ",") }
                let repaired = scored.repairLog.contains { $0.action != .kept } ? "yes" : "no"
                let preferences = "\(scored.preferencesMet)/\(scored.preferencesTotal)"
                let dropped = list(scored.droppedItemIDs)
                var leading: [String] = []
                if let profile {
                    leading.append(profile.padding(toLength: width, withPad: " ", startingAt: 0))
                }
                var fit: [String] = []
                if profile != nil {
                    let share = scored.fit.flatMap { fit in
                        fit.share.map { String(format: "%.2f", $0) + " (\(fit.inside)/\(fit.targeted))" }
                    }
                    fit.append((share ?? "-").padding(toLength: 10, withPad: " ", startingAt: 0))
                }
                let columns =
                    leading + [
                        "\(index + 1)", String(format: "%.2f", scored.report.softScore),
                    ] + fit + [
                        preferences.padding(toLength: max(11, preferences.count), withPad: " ", startingAt: 0),
                        dropped.padding(toLength: max(7, dropped.count), withPad: " ", startingAt: 0),
                        repaired.padding(toLength: 8, withPad: " ", startingAt: 0),
                        list(scored.steppedItemIDs)
                            + (scored.unsteadyItemIDs.isEmpty ? "" : " (unsteady: \(list(scored.unsteadyItemIDs)))"),
                    ]
                lines.append(columns.joined(separator: "  "))
            }
        } else if result.roomProblem == nil {
            lines.append("No layout.")
        }
        for item in result.unplaced { lines.append("Unplaced \(item.itemID): \(item.reason)") }
        for relation in result.failedRelationships {
            lines.append("Relation \(relation.index) failed: \(relation.reason)")
        }
        for problem in result.intentProblems { lines.append("Intent: \(problem)") }
        lines += result.notes
        if result.unjudgedCompleteLayouts > 0 {
            lines.append("unjudged complete layouts \(result.unjudgedCompleteLayouts)")
        }
        lines.append(
            "evaluations \(result.evaluations), \(String(format: "%.2f", seconds)) s, seed \(result.seed)")
        return lines
    }
}
