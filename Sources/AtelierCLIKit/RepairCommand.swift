import ArgumentParser
import AtelierCore
import Foundation

/// `atelier repair`: clears a layout's hard failures by the nearest moves and squares items to the room, or says why
/// it cannot.
public struct RepairCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "repair",
        abstract: "Repair a layout: clear its hard failures by the nearest moves, and square turned items.",
        discussion:
            "Prints each item repair moved or turned, each soft finding it lowered with both scores, the soft score "
            + "before and after, and the reason when it rejects "
            + "the layout. Exits 0 when the result is valid, 1 when repair rejects the layout, and 2 on a usage or "
            + "load error."
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String

    @Option(help: "Write the repaired layout to this JSON file.")
    var output: String?

    @Option(help: "Draw the repaired layout, with its report, to this SVG file.")
    var plan: String?

    @Flag(help: "Leave items turned a few degrees off the room's directions as they are.")
    var noSnap = false

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    /// The standard options, snapping unless `--no-snap`, judging one candidate per processor: one repair has the
    /// machine to itself.
    var options: RepairOptions {
        RepairOptions(snap: !noSnap, batchSize: max(ProcessInfo.processInfo.activeProcessorCount, 1))
    }

    private enum CodingKeys: String, CodingKey {
        case room, layout, output, plan, noSnap
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing what repair did to `output` and problems to `errors`.
    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        let loader = InputLoader(fixturesRoot: fixturesRoot)
        let loadedRoom: Room
        let loadedLayout: Layout
        let prepared: PreparedRoom
        do {
            loadedRoom = try loader.room(room)
            loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
            prepared = try PreparedRoom(loadedRoom)
        } catch {
            print(String(describing: error), to: &errors)
            throw ExitCode(2)
        }
        let result = LayoutRepairer.repair(loadedLayout, in: prepared, options: options)
        for line in Self.lines(result) { print(line, to: &standardOutput) }
        guard let repaired = result.layout else { throw ExitCode.failure }
        if let output {
            try write(try ContractCoding.encoder.encode(repaired), to: output)
            print("Wrote \(output)", to: &standardOutput)
        }
        if let plan {
            let scene = PlanSceneBuilder.build(
                room: loadedRoom, layout: repaired, report: result.report, options: PlanOptions())
            try write(Data(SVGPlanWriter.svg(scene).utf8), to: plan)
            print("Wrote \(plan)", to: &standardOutput)
        }
    }

    /// What repair did, for a person: one line per item it moved, turned or could not place, one per soft finding it
    /// scored lower than the input did (both scores), the soft score, and the rejection.
    static func lines(_ result: RepairResult) -> [String] {
        var lines: [String] = []
        for entry in result.log where entry.action != .kept && entry.action != .rejected {
            lines.append(
                "\(entry.itemID) \(entry.action.rawValue) \(Length.feetAndInches(entry.displacement)), turned "
                    + "\(degrees(entry.rotation))°: \(entry.note)")
        }
        if let rejection = result.rejection {
            let rule = rejection.ruleID.map { ", \($0)" } ?? ""
            let items = rejection.itemIDs.isEmpty ? "" : " [\(rejection.itemIDs.joined(separator: ", "))]"
            lines.append("Rejected (\(rejection.reason.rawValue)\(rule))\(items): \(rejection.message)")
            lines.append("soft score \(format(result.softScoreBefore)); the layout is left as it was")
            return lines
        }
        if lines.isEmpty {
            lines.append("Nothing to repair: every hard rule passes and every item is on the room's directions.")
        }
        for loss in result.softLosses { lines.append("lowered \(loss.description)") }
        lines.append("soft score \(format(result.softScoreBefore)) → \(format(result.softScoreAfter ?? 0))")
        return lines
    }

    private static func format(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private static func degrees(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    private func write(_ data: Data, to path: String) throws {
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
