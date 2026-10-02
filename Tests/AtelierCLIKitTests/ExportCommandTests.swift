import ArgumentParser
import Foundation
import Testing

@testable import AtelierCLIKit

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
}
