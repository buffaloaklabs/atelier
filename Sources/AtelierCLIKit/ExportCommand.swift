import ArgumentParser
import AtelierCore
import AtelierStudio
import AtelierUSD
import Foundation

/// `atelier export`: writes a room and layout in a format another program opens.
public struct ExportCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "export",
        abstract: "Write a room and layout for another program to open.",
        subcommands: [ExportUSDZCommand.self, ExportCoveringsCommand.self]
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
            measures what the room file says. With --pieces, an item naming a piece of that catalog whose model passes \
            the catalog's checks is drawn as the model, scaled to the item's size; the export prints a note for each \
            model drawn as a box. With --images, a house's images folder, each wall image and rug piece's image is \
            stretched over its wall or rug, and a wall art piece's picture is drawn on its panel in place of its \
            model; without it, or for an image the folder lacks, the surface is drawn in its color with a note. Exits \
            2 on a usage or load error.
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

    @Option(help: "A house's pieces folder, holding catalog.json and models/, whose models replace the pieces' boxes.")
    var pieces: String?

    @Option(help: "A house's images folder, whose images cover the walls, rugs and wall art that name them.")
    var images: String?

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, output, ceiling, wallOpacity, pieces, images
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

        var models: [String: URL] = [:]
        var notes: [String] = []
        var listed: [Piece] = []
        if let pieces {
            let catalog = PieceCatalog(url: URL(fileURLWithPath: pieces))
            do {
                listed = try catalog.pieces()
            } catch {
                print(error.description, to: &errors)
                throw ExitCode(2)
            }
            let named = Set(loadedLayout?.items.compactMap(\.pieceID) ?? [])
            for piece in listed where named.contains(piece.id) && piece.drawsModel {
                switch catalog.modelURL(for: piece) {
                case .success(let file): models[piece.id] = file
                case .failure(let problem): notes.append("\(piece.id): its model is drawn as a box: \(problem)")
                }
            }
        }

        // Images (decisions 825 and 1194): the rugs' and wall art's from the catalog, the files from --images; without
        // it every image is drawn in its surface's color, and the exporter notes each.
        let library = images.map { SurfaceImageLibrary(url: URL(fileURLWithPath: $0)) }
        let found = VisionExport.surfaceImages(
            room: loadedRoom, layout: loadedLayout, pieces: listed, library: library)

        let url = URL(fileURLWithPath: output)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let result = try USDExporter.export(
                room: loadedRoom, layout: loadedLayout, to: url,
                options: USDExportOptions(
                    includeCeiling: ceiling, wallOpacity: wallOpacity, pieceModels: models, imageFiles: found.files,
                    pieceImages: found.pieceImages))
            notes += result.notes
        } catch let error as USDExportError {
            print(error.description, to: &errors)
            throw ExitCode.failure
        } catch {
            print("Could not write \(url.path): \(error.localizedDescription)", to: &errors)
            throw ExitCode.failure
        }
        for note in notes { print("Note: \(note)", to: &standardOutput) }
        print("Wrote \(url.path)", to: &standardOutput)
    }
}

/// `atelier export coverings`: a layout's proposed window coverings, keyed by MagicPlan uid, as JSON for the house
/// project's session to read (decision 898; `docs/coverings-export.md`).
public struct ExportCoveringsCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "coverings",
        abstract: "Write a layout's proposed window coverings, by MagicPlan uid, as JSON.",
        discussion: """
            Each covering with its type, mount, material, color and the extent it is assumed to take on its wall, in \
            meters, and any place that extent would run into a neighboring opening or past a wall's end. An opening \
            with no MagicPlan uid (a room added before openings recorded it) is listed under "unplaced". Exits 1 when \
            the layout proposes no coverings or the file cannot be written, 2 on a usage or load error.
            """
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String

    @Option(help: "The file to write, ending in .json.")
    var output: String

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, output
    }

    public func validate() throws {
        guard URL(fileURLWithPath: output).pathExtension.lowercased() == "json" else {
            throw ArgumentParser.ValidationError("--output must end in .json.")
        }
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    func run(output standardOutput: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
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
        var variant = URL(fileURLWithPath: layout).deletingPathExtension().lastPathComponent
        if variant.hasSuffix(".layout") { variant.removeLast(".layout".count) }
        guard let export = CoveringsExport.make(room: loadedRoom, layout: loadedLayout, variant: variant) else {
            print("The layout proposes no window coverings.", to: &errors)
            throw ExitCode.failure
        }
        let url = URL(fileURLWithPath: output)
        do {
            try export.write(to: url)
        } catch {
            print("Could not write \(url.path): \(error.localizedDescription)", to: &errors)
            throw ExitCode.failure
        }
        for entry in export.unplaced { print("Note: \(entry.openingID): \(entry.reason)", to: &standardOutput) }
        print("Wrote \(url.path)", to: &standardOutput)
    }
}
