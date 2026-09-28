import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation

/// `atelier design`: one layout from one model on the direct path, scored and printed.
public struct DesignCommand: AsyncParsableCommand, Sendable {
    public static let configuration = CommandConfiguration(
        commandName: "design",
        abstract: "Ask a model for one layout of a room and print its rule report.",
        discussion: """
            The call is counted in the budget ledger. Exits 0 when the layout is valid, 1 when a hard rule fails or \
            the model gave no usable layout, 2 on a usage or load error, and 3 when the budget is spent.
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

    @Option(help: "Write the layout JSON here.")
    var output: String?

    @Option(help: "Write the plan, with the rule report drawn on it, as SVG here.")
    var plan: String?

    @Flag(help: "Do not attach the plan image to the prompt.")
    var noImage = false

    @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
    var cap: Int?

    public init() {}

    public func run() async throws {
        try await Interrupt.cancellingOnSignal { try await run(console: .standard) }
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
        let descriptor = try environment.descriptor(model)
        let generator = try DirectLayoutGenerator(
            descriptor: descriptor, attachPlanImage: !noImage, planImages: RenderedPlanImages())
        let ledger = try environment.ledger(cap: cap)
        let reservation: BudgetLedger.Reservation
        do {
            reservation = try await ledger.reserve(model: model, billing: descriptor.billing)
        } catch let error as BudgetError {
            console.error(error.description)
            throw ExitCode(3)
        }
        let result = await generator.generate(room: loadedRoom, brief: designBrief)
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
            throw ExitCode.failure
        }
        if let output {
            try write(try ContractCoding.encoder.encode(layout), to: output)
            console.output("Wrote \(output)")
        }
        if let plan {
            try write(Data(RenderedPlanSVG().svg(room: loadedRoom, layout: layout, report: report).utf8), to: plan)
            console.output("Wrote \(plan)")
        }
        console.output(ReportFormatter.text(report, room: loadedRoom, layout: layout, verbose: false))
        if !report.isValid { throw ExitCode.failure }
    }

    /// The brief from `--brief`: a `DesignBrief` JSON file, a text file, or the argument's own text.
    private func loadBrief(for room: Room) throws -> DesignBrief {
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
