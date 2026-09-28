import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct FixturesCommandTests {
    @Test func fixturesCommandCoversEveryFile() throws {
        let command = try FixturesCommand.parse(["--root", fixturesRoot.path])
        var output = ""
        var errors = ""
        try command.run(output: &output, errors: &errors)
        #expect(errors.isEmpty)

        let catalog = FixtureCatalog(root: fixturesRoot)
        let lines = output.split(separator: "\n").map(String.init)
        var expected = 0
        for room in catalog.rooms() {
            expected += 1
            #expect(lines.contains { $0.hasPrefix("ok  room    \(room) ") || $0 == "ok  room    \(room)" }, "\(room)")
            for variant in catalog.layouts(forRoom: room) {
                expected += 1
                #expect(lines.contains { $0.hasPrefix("ok  layout  \(room)/\(variant) ") }, "\(room)/\(variant)")
            }
        }
        #expect(lines.filter { $0.hasPrefix("ok  ") }.count == expected)
        #expect(lines.last == "\(expected) fixtures, all valid.")
    }

    @Test func evalCasesAndTheirReferenceLayoutsAreChecked() throws {
        let evals = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals")
        let command = try FixturesCommand.parse(["--root", fixturesRoot.path, "--evals", evals.path])
        var output = ""
        var errors = ""
        try command.run(output: &output, errors: &errors)
        #expect(errors.isEmpty, "\(errors)")
        let cases = output.split(separator: "\n").filter { $0.hasPrefix("ok  case    ") }
        #expect(cases.count == 16)
        #expect(cases.contains { $0.hasPrefix("ok  case    living-rect--family-movie-nights  reference passes ") })
    }

    @Test func aReferenceThatDoesNotPassFailsTheCommand() throws {
        let evals = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: evals) }
        let source = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals")
        let id = "living-rect--family-movie-nights"
        try FileManager.default.createDirectory(
            at: evals.appendingPathComponent("cases"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: evals.appendingPathComponent("reference"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: source.appendingPathComponent("cases/\(id).case.json"),
            to: evals.appendingPathComponent("cases/\(id).case.json"))
        // A reference with no items passes nothing the case requires.
        var layout = try ContractCoding.decoder.decode(
            Layout.self, from: Data(contentsOf: source.appendingPathComponent("reference/\(id).layout.json")))
        layout.items.removeAll { $0.kind == .rug }
        try ContractCoding.encoder.encode(layout).write(to: evals.appendingPathComponent("reference/\(id).layout.json"))

        let command = try FixturesCommand.parse(["--root", fixturesRoot.path, "--evals", evals.path])
        var output = ""
        var errors = ""
        #expect(throws: ExitCode.failure) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("FAIL case    \(id): no item of kind rug"), "\(errors)")
    }

    @Test func aBrokenFileFailsTheCommand() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let rooms = root.appendingPathComponent("rooms")
        let layouts = root.appendingPathComponent("layouts/living-rect")
        try FileManager.default.createDirectory(at: rooms, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layouts, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixturesRoot.appendingPathComponent("rooms/living-rect.room.json"),
            to: rooms.appendingPathComponent("living-rect.room.json"))
        try Data("{\"schemaVersion\": 1}".utf8).write(to: layouts.appendingPathComponent("bad.layout.json"))

        let command = try FixturesCommand.parse(["--root", root.path])
        var output = ""
        var errors = ""
        #expect(throws: ExitCode.failure) { try command.run(output: &output, errors: &errors) }
        #expect(output.contains("ok  room    living-rect"))
        #expect(errors.contains("FAIL layout  living-rect/bad"))
        #expect(output.hasSuffix("2 fixtures, 1 failed.\n"))
    }

    @Test func aMissingOrEmptyRootFails() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        for directory in [root.appendingPathComponent("missing"), root] {
            let command = try FixturesCommand.parse(["--root", directory.path])
            var output = ""
            var errors = ""
            #expect(throws: ExitCode.failure) { try command.run(output: &output, errors: &errors) }
            #expect(errors.contains(directory.path), "\(errors)")
        }
    }
}
