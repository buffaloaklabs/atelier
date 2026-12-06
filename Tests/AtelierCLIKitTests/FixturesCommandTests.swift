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
        expected += 1
        #expect(lines.contains("ok  pieces  catalog  5 pieces"))
        expected += 1
        #expect(lines.contains("ok  script  studio/design-script  4 attempts"))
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
        let intents = output.split(separator: "\n").filter { $0.hasPrefix("ok  intent  ") }
        #expect(intents.count == 16)
        #expect(intents.contains { $0.hasPrefix("ok  intent  living-rect--family-movie-nights  ") })
    }

    @Test func anIntentThatDoesNotValidateOrLacksACaseFailsTheCommand() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let id = "living-rect--family-movie-nights"
        let source = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals")
        for directory in ["rooms", "intents", "evals/cases", "evals/reference"] {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try FileManager.default.copyItem(
            at: fixturesRoot.appendingPathComponent("rooms/living-rect.room.json"),
            to: root.appendingPathComponent("rooms/living-rect.room.json"))
        for file in ["cases/\(id).case.json", "reference/\(id).layout.json"] {
            try FileManager.default.copyItem(
                at: source.appendingPathComponent(file), to: root.appendingPathComponent("evals/\(file)"))
        }
        var intent = try FixtureCatalog(root: fixturesRoot).intent(id)
        intent.relationships.append(.againstWall(item: "ghost-1", wallID: nil))
        try ContractCoding.encoder.encode(intent).write(to: root.appendingPathComponent("intents/\(id).intent.json"))
        try FileManager.default.copyItem(
            at: fixturesRoot.appendingPathComponent("intents/\(id).intent.json"),
            to: root.appendingPathComponent("intents/stray.intent.json"))

        let command = try FixturesCommand.parse([
            "--root", root.path, "--evals", root.appendingPathComponent("evals").path,
        ])
        var output = ""
        var errors = ""
        #expect(throws: ExitCode.failure) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("FAIL intent  \(id): "), "\(errors)")
        #expect(errors.contains("names unknown item 'ghost-1'"), "\(errors)")
        #expect(errors.contains("FAIL intent  stray: no eval case named 'stray'"), "\(errors)")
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

    /// A piece catalog that does not validate fails the command (decision 305).
    @Test func aBrokenPieceCatalogFailsTheCommand() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let rooms = root.appendingPathComponent("rooms")
        let pieces = root.appendingPathComponent("pieces")
        try FileManager.default.createDirectory(at: rooms, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: pieces, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: fixturesRoot.appendingPathComponent("rooms/living-rect.room.json"),
            to: rooms.appendingPathComponent("living-rect.room.json"))
        var list = try FixtureCatalog(root: fixturesRoot).pieces()
        list.pieces.append(list.pieces[0])
        try ContractCoding.encoder.encode(list).write(to: pieces.appendingPathComponent("catalog.json"))

        let command = try FixturesCommand.parse(["--root", root.path])
        var output = ""
        var errors = ""
        #expect(throws: ExitCode.failure) { try command.run(output: &output, errors: &errors) }
        #expect(errors.contains("FAIL pieces  catalog"))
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
