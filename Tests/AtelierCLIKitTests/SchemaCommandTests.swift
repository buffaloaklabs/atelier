import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct SchemaCommandTests {
    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func outputWritesOneFilePerContract() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try SchemaCommand.parse(["--output", directory.path])
        try command.run()
        let written = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        #expect(
            written == [
                "DesignIntent.schema.json", "EditOperation.schema.json", "Layout.schema.json",
                "ProjectManifest.schema.json", "Room.schema.json",
            ])
    }

    @Test func checkPassesOnFreshOutput() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try SchemaCommand.write(to: directory)
        #expect(try SchemaCommand.differences(in: directory) == [])
        var command = try SchemaCommand.parse(["--check", directory.path])
        try command.run()
    }

    @Test func checkFailsAndNamesTheFilesThatDiffer() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try SchemaCommand.write(to: directory)
        try Data("{}".utf8).write(to: directory.appendingPathComponent("Room.schema.json"))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("Layout.schema.json"))
        try Data("{}".utf8).write(to: directory.appendingPathComponent("Stale.schema.json"))

        #expect(
            try SchemaCommand.differences(in: directory) == [
                "Layout.schema.json (missing)", "Room.schema.json (differs)", "Stale.schema.json (not generated)",
            ])
        var command = try SchemaCommand.parse(["--check", directory.path])
        #expect(throws: ExitCode.failure) { try command.run() }
    }

    @Test func outputAndCheckAreMutuallyExclusive() {
        #expect(throws: (any Error).self) { try SchemaCommand.parse(["--output", "a", "--check", "b"]) }
        #expect(throws: (any Error).self) { try SchemaCommand.parse([]) }
    }

    @Test func rootCommandListsSchema() {
        #expect(AtelierCommand.helpMessage().contains("schema"))
    }
}
