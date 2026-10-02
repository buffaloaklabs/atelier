import ArgumentParser
import AtelierCore
import AtelierUSD
import Foundation

/// `atelier export`: writes a room and layout in a format another program opens.
public struct ExportCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Write a room and layout for another program to open.",
        subcommands: [ExportUSDZCommand.self]
    )

    public init() {}
}

/// `atelier export usdz`: a room, and optionally a layout, as a USDZ file to open in Quick Look at true scale.
public struct ExportUSDZCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "usdz",
        abstract: "Write a room, and optionally a layout, as a USDZ file for Quick Look at true scale.",
        discussion: """
            Meters, Y up, in the room's own frame. Walls are 10 cm thick outside the wall line, so the room's inside \
            measures what the room file says. Exits 2 on a usage or load error.
            """
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String?

    @Option(help: "The file to write, ending in .usdz.")
    var output: String

    @Flag(help: "Close the room with a ceiling.")
    var ceiling = false

    @Option(help: "The walls' opacity, greater than 0 and at most 1; below 1 the walls are translucent.")
    var wallOpacity = 1.0

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, output, ceiling, wallOpacity
    }

    public func validate() throws {
        guard URL(fileURLWithPath: output).pathExtension.lowercased() == "usdz" else {
            throw ArgumentParser.ValidationError("--output must end in .usdz.")
        }
        guard wallOpacity.isFinite, wallOpacity > 0, wallOpacity <= 1 else {
            throw ArgumentParser.ValidationError("--wall-opacity must be greater than 0 and at most 1.")
        }
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing what it did to `output` and problems to `errors`. Exits 2 when an input cannot be
    /// loaded, 1 when the file cannot be written.
    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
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

        let url = URL(fileURLWithPath: output)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try USDExporter.export(
                room: loadedRoom, layout: loadedLayout, to: url,
                options: USDExportOptions(includeCeiling: ceiling, wallOpacity: wallOpacity))
        } catch let error as USDExportError {
            print(error.description, to: &errors)
            throw ExitCode.failure
        } catch {
            print("Could not write \(url.path): \(error.localizedDescription)", to: &errors)
            throw ExitCode.failure
        }
        print("Wrote \(url.path)", to: &standardOutput)
    }
}
