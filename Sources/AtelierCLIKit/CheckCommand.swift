import ArgumentParser
import AtelierCore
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

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, json, verbose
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
        let report = RuleCatalog.standard.evaluate(room: loadedRoom, layout: loadedLayout)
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
}
