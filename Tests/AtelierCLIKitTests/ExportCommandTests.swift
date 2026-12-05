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
}
