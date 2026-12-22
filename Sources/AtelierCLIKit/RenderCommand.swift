import ArgumentParser
import AtelierCore
import Foundation

/// `atelier render`: draws a room, and optionally a layout and its rule report, as a top-down plan.
public struct RenderCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "render",
        abstract: "Draw a room, and optionally a layout, as a top-down plan in SVG or PNG."
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String?

    @Option(help: "The file to write. Its extension, .svg or .png, picks the format.")
    var output: String

    @Flag(help: "Evaluate the design rules, and draw clearances and violations.")
    var report = false

    @Flag(help: "With --report, draw the violations as if no finding were ignored in the layout.")
    var noIgnores = false

    @Flag(help: "With --report, draw every clearance zone and walkway, not only those of findings that did not pass.")
    var allClearances = false

    @Flag(inversion: .prefixedNo, help: "Draw wall dimensions in feet and inches.")
    var dimensions = true

    @Flag(inversion: .prefixedNo, help: "Draw rulers in meters along the top and left of the room.")
    var ticks = true

    @Option(help: "PNG pixels per plan pixel; the plan has 100 pixels per meter.")
    var scale = 2.0

    @Option(help: "The plan's look: classic, the one models and eval reports see, or blueprint, the studio's.")
    var look = "classic"

    @Option(help: "For a PNG of a blueprint plan, its theme: light or dark. An SVG carries both.")
    var theme: String?

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, output, report, noIgnores, allClearances, dimensions, ticks, scale, look, theme
    }

    public func validate() throws {
        let format = URL(fileURLWithPath: output).pathExtension.lowercased()
        guard format == "svg" || format == "png" else {
            throw ArgumentParser.ValidationError("--output must end in .svg or .png.")
        }
        guard !report || layout != nil else {
            throw ArgumentParser.ValidationError("--report needs a layout.")
        }
        guard !noIgnores || report else {
            throw ArgumentParser.ValidationError("--no-ignores needs --report.")
        }
        guard scale.isFinite, scale > 0 else {
            throw ArgumentParser.ValidationError("--scale must be a positive number.")
        }
        guard PlanOptions.Look(rawValue: look) != nil else {
            throw ArgumentParser.ValidationError("--look must be classic or blueprint.")
        }
        guard theme == nil || theme == "light" || theme == "dark" else {
            throw ArgumentParser.ValidationError("--theme must be light or dark.")
        }
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing what it did to `output` and problems to `errors`. Exits 2 when an input cannot be
    /// loaded.
    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        let isPNG = URL(fileURLWithPath: output).pathExtension.lowercased() == "png"
        if theme != nil && !isPNG {
            print("--theme is for a PNG: an SVG carries the light theme and the dark one.", to: &errors)
            throw ExitCode(2)
        }
        let loader = InputLoader(fixturesRoot: fixturesRoot)
        let loadedRoom: Room
        let loadedLayout: Layout?
        do {
            loadedRoom = try loader.room(room)
            loadedLayout = try layout.map { name throws(LoadError) in
                try loader.layout(name, roomArgument: room, room: loadedRoom)
            }
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
        let ignores: IgnorePolicy = noIgnores ? .none : .layout
        let ruleReport =
            report
            ? loadedLayout.map { RuleCatalog.standard.evaluate(room: loadedRoom, layout: $0, ignores: ignores) } : nil
        let scene = PlanSceneBuilder.build(
            room: loadedRoom, layout: loadedLayout, report: ruleReport,
            options: PlanOptions(
                showClearances: allClearances ? .all : .failing, showDimensions: dimensions, showCoordinateTicks: ticks,
                look: PlanOptions.Look(rawValue: look) ?? .classic)
        )

        let url = URL(fileURLWithPath: output)
        let data: Data
        if url.pathExtension.lowercased() == "png" {
            guard let png = CGPlanRasterizer.png(scene, scale: scale, dark: theme == "dark") else {
                print("Could not draw the plan as PNG.", to: &errors)
                throw ExitCode.failure
            }
            data = png
        } else {
            data = Data(SVGPlanWriter.svg(scene).utf8)
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        print("Wrote \(url.path)", to: &standardOutput)
    }
}
