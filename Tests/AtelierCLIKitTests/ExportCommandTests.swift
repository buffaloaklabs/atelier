import ArgumentParser
import Foundation
import Testing

@testable import AtelierCLIKit
@testable import AtelierCore
@testable import AtelierStudio

struct ExportCommandTests {
    private func export(_ arguments: [String]) throws -> (output: String, errors: String) {
        var command = try ExportUSDZCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        try command.run(output: &output, errors: &errors)
        return (output, errors)
    }

    @Test func exportCommandWritesAFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("nested/living-rect.usdz")
        let result = try export(["living-rect", "good", "--output", url.path])
        #expect(result.output == "Wrote \(url.path)\n")
        #expect(result.errors.isEmpty)
        let data = try Data(contentsOf: url)
        // A USDZ package is a zip archive.
        #expect(data.prefix(4) == Data([0x50, 0x4B, 0x03, 0x04]))
    }

    @Test func exportsARoomAlone() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("room.usdz")
        _ = try export(["bedroom-bay", "--ceiling", "--wall-opacity", "0.5", "--output", url.path])
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func isReachedAsExportUSDZ() throws {
        let command = try AtelierCommand.parseAsRoot(["export", "usdz", "living-rect", "--output", "room.usdz"])
        #expect(command is ExportUSDZCommand)
    }

    @Test func unknownFixtureExitsTwo() throws {
        var command = try ExportUSDZCommand.parse(["no-such-room", "--output", "unused.usdz"])
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        #expect(throws: ExitCode(2)) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("no-such-room"))
        #expect(output.isEmpty)
    }

    @Test func aLayoutThatFailsValidationExitsTwo() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let good = fixturesRoot.appendingPathComponent("layouts/living-rect/good.layout.json")
        var json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: good)) as? [String: Any])
        var items = try #require(json["items"] as? [[String: Any]])
        items[0]["yawDegrees"] = 400
        json["items"] = items
        let layout = directory.appendingPathComponent("bad.layout.json")
        try JSONSerialization.data(withJSONObject: json).write(to: layout)
        let output = directory.appendingPathComponent("room.usdz")
        var command = try ExportUSDZCommand.parse(["living-rect", layout.path, "--output", output.path])
        command.fixturesRoot = fixturesRoot
        var standardOutput = ""
        var errors = ""
        #expect(throws: ExitCode(2)) { try command.run(output: &standardOutput, errors: &errors) }
        #expect(errors.contains("invalid"))
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func anOutputThatCannotBeWrittenExitsOneAndNamesThePath() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The output's folder would have to be where a regular file is.
        let file = directory.appendingPathComponent("a-file")
        try Data("x".utf8).write(to: file)
        let underFile = file.appendingPathComponent("room.usdz")
        // A folder that cannot be written.
        let locked = directory.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let inLocked = locked.appendingPathComponent("room.usdz")
        for output in [underFile, inLocked] {
            var command = try ExportUSDZCommand.parse(["living-rect", "good", "--output", output.path])
            command.fixturesRoot = fixturesRoot
            var standardOutput = ""
            var errors = ""
            #expect(throws: ExitCode.failure) { try command.run(output: &standardOutput, errors: &errors) }
            #expect(errors.hasPrefix("Could not write \(output.path): "), "\(errors)")
            #expect(standardOutput.isEmpty)
        }
    }

    @Test func rejectsBadArguments() {
        #expect(throws: (any Error).self) { try ExportUSDZCommand.parse(["living-rect", "--output", "room.usda"]) }
        #expect(throws: (any Error).self) {
            try ExportUSDZCommand.parse(["living-rect", "--wall-opacity", "1.5", "--output", "room.usdz"])
        }
        #expect(throws: (any Error).self) {
            try ExportUSDZCommand.parse(["living-rect", "--wall-opacity", "0", "--output", "room.usdz"])
        }
    }

    /// `--pieces` reads a catalog through `PieceCatalog`: a piece whose model cannot be measured is drawn as a box,
    /// with a note, and the export still succeeds (decision 312). The model here is made up and no USD.
    @Test func exportReadsPiecesFromACatalog() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let pieces = directory.appendingPathComponent("pieces")
        let catalog = PieceCatalog(url: pieces)
        let piece = try catalog.add(
            PieceDraft(name: "Harbor Sofa", kind: .sofa, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838)))
        let model = directory.appendingPathComponent("made-up.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: model)
        try catalog.attachModel(from: model, to: piece.id)
        var layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = piece.id
        let layoutURL = directory.appendingPathComponent("good.layout.json")
        try ContractCoding.encoder.encode(layout).write(to: layoutURL)
        let url = directory.appendingPathComponent("living-rect.usdz")
        let result = try export(["living-rect", layoutURL.path, "--pieces", pieces.path, "--output", url.path])
        #expect(result.errors.isEmpty)
        #expect(result.output.contains("Note: sofa-1: its model is drawn as a box"))
        #expect(result.output.hasSuffix("Wrote \(url.path)\n"))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    /// A room with a made-up image on wall-2, written beside an images folder holding it (decision 825).
    private func roomWithWallImage(in directory: URL) throws -> (room: URL, images: URL, image: SurfaceImage) {
        let images = directory.appendingPathComponent("images")
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 3, count: 40)
        let image = try SurfaceImageLibrary(url: images).store(
            PreparedSurfaceImage(bytes: bytes, fileExtension: .png, pixelWidth: 1, pixelHeight: 1))
        var room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: image))
        ])
        let roomURL = directory.appendingPathComponent("living-rect.room.json")
        try ContractCoding.encoder.encode(try room.validated()).write(to: roomURL)
        return (roomURL, images, image)
    }

    @Test func exportCommandDrawsImagesWithImagesFolder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (room, images, _) = try roomWithWallImage(in: directory)
        let url = directory.appendingPathComponent("imaged.usdz")
        let result = try export([room.path, "--images", images.path, "--output", url.path])
        #expect(result.errors.isEmpty)
        #expect(result.output == "Wrote \(url.path)\n")
        let listing = try zipEntries(url)
        #expect(listing.contains { $0.hasSuffix(".png") })
    }

    @Test func exportCommandWithoutImagesFolderNotes() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (room, _, image) = try roomWithWallImage(in: directory)
        let url = directory.appendingPathComponent("plain.usdz")
        let result = try export([room.path, "--output", url.path])
        #expect(
            result.output.contains(
                "Note: wall-2: its image \(image.fileName) is not on this Mac, so it is drawn in its color."))
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    private func zipEntries(_ url: URL) throws -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zipinfo")
        process.arguments = ["-1", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.split(separator: "\n").map(String.init)
    }

    private func exportCoverings(_ arguments: [String]) throws -> (output: String, errors: String) {
        var command = try ExportCoveringsCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        try command.run(output: &output, errors: &errors)
        return (output, errors)
    }

    @Test func coveringsAreReachedAndRefuseALayoutThatProposesNone() throws {
        let command = try AtelierCommand.parseAsRoot([
            "export", "coverings", "living-rect", "good", "--output", "c.json",
        ])
        #expect(command is ExportCoveringsCommand)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("coverings.json")
        var errors = ""
        var output = ""
        var refused = try ExportCoveringsCommand.parse(["living-rect", "good", "--output", url.path])
        refused.fixturesRoot = fixturesRoot
        #expect(throws: ExitCode.failure) { try refused.run(output: &output, errors: &errors) }
        #expect(errors.contains("proposes no window coverings") && !FileManager.default.fileExists(atPath: url.path))
        #expect(throws: (any Error).self) {
            try ExportCoveringsCommand.parse(["living-rect", "good", "--output", "c.txt"]).validate()
        }
    }

    @Test func coveringsAreWrittenForALayoutThatProposesThem() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var room = try FixtureCatalog(root: fixturesRoot).room("living-rect").validated()
        let window = try #require(room.openings.first { $0.kind == .window })
        for index in room.openings.indices { room.openings[index].sourceUID = "example-uid-\(room.openings[index].id)" }
        room.schemaVersion = room.lowestSchemaVersion
        var layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
        layout.proposedCoverings = [
            OpeningCovering(openingID: window.id, covering: WindowCovering(type: .roman, source: .designer))
        ]
        let roomFile = directory.appendingPathComponent("made-up.room.json")
        let layoutFile = directory.appendingPathComponent("made-up-variant.layout.json")
        try ContractCoding.encoder.encode(room).write(to: roomFile)
        try ContractCoding.encoder.encode(layout).write(to: layoutFile)
        let url = directory.appendingPathComponent("out/coverings.json")
        let result = try exportCoverings([roomFile.path, layoutFile.path, "--output", url.path])
        #expect(result.output == "Wrote \(url.path)\n")
        let back = try ContractCoding.decoder.decode(CoveringsExport.self, from: Data(contentsOf: url))
        #expect(back.variant == "made-up-variant" && back.openings.map(\.uid) == ["example-uid-\(window.id)"])
    }
}
