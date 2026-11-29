import ArgumentParser
import AtelierCore
import AtelierDesigner
import Foundation

/// `atelier check`: evaluates every design rule on a layout and prints the report.
public struct CheckCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Evaluate the design rules on a layout.",
        discussion: "Exits 0 when the layout is valid, 1 when a hard rule fails, and 2 on a usage or load error."
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String

    @Flag(help: "Print the rule report as JSON.")
    var json = false

    @Flag(help: "List every rule and finding, including passes and rules that do not apply.")
    var verbose = false

    @Option(
        help: ArgumentHelp(
            "The ID of a design profile to evaluate under; without it, the layout's own profile when it names a loaded "
                + "one.",
            valueName: "id"))
    var profile: String?

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, json, verbose, profile
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing the report to `output` and problems to `errors`.
    func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        let loader = InputLoader(fixturesRoot: fixturesRoot)
        let loadedRoom: Room
        let loadedLayout: Layout
        do {
            loadedRoom = try loader.room(room)
            loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
        let chosen = try resolveProfile(for: loadedLayout, errors: &errors)
        let report = RuleCatalog.standard.evaluate(room: loadedRoom, layout: loadedLayout, profile: chosen)
        if json {
            let data: Data
            do {
                data = try ContractCoding.encoder.encode(report)
            } catch {
                print("The report could not be encoded as JSON: \(error)", to: &errors)
                throw ExitCode(2)
            }
            print(String(decoding: data, as: UTF8.self), to: &output)
        } else {
            print(
                ReportFormatter.text(report, room: loadedRoom, layout: loadedLayout, verbose: verbose), terminator: "",
                to: &output)
        }
        if !report.isValid { throw ExitCode.failure }
    }

    /// The profile to evaluate under: `--profile`, which must name a loaded profile (else exit 2), or the layout's
    /// `provenance.profileID` when it names one. A layout naming a profile that cannot be loaded is checked with none,
    /// with a note on `errors`. The playbook is read only when a profile is asked for.
    private func resolveProfile(
        for layout: Layout, errors: inout some TextOutputStream
    ) throws -> DesignProfile? {
        guard let id = profile ?? layout.provenance.profileID else { return nil }
        let given = profile != nil
        let playbook: Playbook
        do throws(PlaybookError) {
            playbook = try PlaybookCommand.load(CommandEnvironment.current.variables)
        } catch {
            if given {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            print(
                "The layout names profile '\(id)', but the playbook could not be loaded (\(error.description)); "
                    + "checking with no profile.", to: &errors)
            return nil
        }
        if let found = playbook.profile(id: id) { return found }
        let known = playbook.profiles.map(\.id).joined(separator: ", ")
        if given {
            print("No profile with ID '\(id)'; the profiles are \(known).", to: &errors)
            throw ExitCode(2)
        }
        print(
            "The layout names profile '\(id)', which is not loaded (the profiles are \(known)); checking with no "
                + "profile.", to: &errors)
        return nil
    }
}
