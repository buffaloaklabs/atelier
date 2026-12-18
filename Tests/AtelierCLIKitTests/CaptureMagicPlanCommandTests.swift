import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier capture magicplan` and `atelier capture synthesize-magicplan` (decision 359), on made-up plans only.
@Suite(.serialized)
struct CaptureMagicPlanCommandTests {
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func synthesize(into folder: URL, traps: Bool = false) throws {
        var command = try AtelierCommand.parseAsRoot(
            [
                "capture", "synthesize-magicplan", "--room", "living-rect", "--room", "bedroom-rect", "--output",
                folder.path, "--fixtures", fixtures.path,
            ] + (traps ? ["--traps"] : []))
        try command.run()
    }

    @Test func aMadeUpPlanImports() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan)
        #expect(FileManager.default.fileExists(atPath: plan.appending(path: "plan.xml").path))
        let output = directory.appending(path: "rooms")
        let command = try #require(
            try AtelierCommand.parseAsRoot(["capture", "magicplan", plan.path, "--output", output.path, "--log"])
                as? CaptureCommand.Magicplan)
        try command.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: output.path).sorted()
        #expect(files == ["bedroom.log.json", "bedroom.room.json", "living-room.log.json", "living-room.room.json"])
        let room = try ContractCoding.decoder.decode(
            Room.self, from: Data(contentsOf: output.appending(path: "living-room.room.json")))
        #expect(room.provenance.source == .magicPlan)
        #expect(room.opening("door-1")?.swing == nil)
    }

    @Test func itPrintsGapsProposalsAndUnconfirmedValues() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        let result = try MagicPlanImporterForTests.run(directory)
        let lines = result.flatMap { CaptureCommand.Magicplan.lines($0, stem: $0.extracted.room.id) }
        let text = lines.joined(separator: "\n")
        #expect(text.contains("Still to supply by hand:"))
        #expect(text.contains("door-1: say whether it is a door or a closet door"))
        #expect(text.contains("Proposed by MagicPlan: door-1 hinged, hinge on the right, opens into the room"))
        #expect(text.contains("Unconfirmed (MagicPlan never had a value; measure it):"))
        #expect(text.contains("ceiling height 8′ 2½″"))  // the hall's, its floor's 2.5 m
        #expect(text.contains("window-1 sill 3′ 3½″"))  // the laundry's window, on MagicPlan's 1.0 m default
    }

    @Test func aRoomThatDoesNotValidateIsReportedAndNotWritten() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan, traps: true)
        let output = directory.appending(path: "rooms")
        var command = try AtelierCommand.parseAsRoot(["capture", "magicplan", plan.path, "--output", output.path])
        try command.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: output.path)
        #expect(files.contains("made-up-hall.room.json"))
        #expect(!files.contains("made-up-laundry.room.json"))
        let laundry = try #require(
            try MagicPlanImporterForTests.run(plan).first { $0.extracted.room.name == "Made-up Laundry" })
        let text = CaptureCommand.Magicplan.lines(laundry, stem: "made-up-laundry").joined(separator: "\n")
        #expect(text.contains("Does not validate, so it is not written"))
    }

    @Test func anUnknownFloorIsAUsageError() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        var command = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "out").path, "--floor",
            "No Such Floor",
        ])
        #expect(throws: ExitCode(2)) { try command.run() }
        var floor = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "one").path, "--floor",
            "Made-up Upstairs",
        ])
        try floor.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "one").path)
        #expect(files == ["made-up-bedroom.room.json"])
    }

    @Test func anEmptyFolderFails() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "out").path,
        ])
        #expect(throws: ExitCode.failure) { try command.run() }
    }

    // MARK: --after (decision 1048)

    @Test func afterWritesBothPlans() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-rect", "--output",
            directory.appending(path: "before").path,
            "--after", directory.appending(path: "after").path, "--fixtures", fixtures.path,
        ])
        try command.run()
        let before = try MagicPlanImporterForTests.run(directory.appending(path: "before"))
        let after = try MagicPlanImporterForTests.run(directory.appending(path: "after"))
        #expect(before.count == 1 && after.count == 1)
        #expect(before[0].extracted.room.sourceUID == after[0].extracted.room.sourceUID)
        #expect(before[0].extracted.room.outline.count == 4 && after[0].extracted.room.outline.count == 6)
    }

    @Test(arguments: [
        ["--room", "living-rect", "--room", "bedroom-rect"], ["--room", "living-rect", "--traps"],
    ])
    func afterTakesOneRoomWithoutTraps(arguments: [String]) throws {
        #expect(throws: (any Error).self) {
            _ = try AtelierCommand.parseAsRoot(
                ["capture", "synthesize-magicplan"] + arguments + [
                    "--output", "/nonexistent/a", "--after", "/nonexistent/b",
                ])
        }
    }

    @Test func afterRefusesAnotherShape() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-l-shaped", "--output",
            directory.appending(path: "a").path,
            "--after", directory.appending(path: "b").path, "--fixtures", fixtures.path,
        ])
        #expect(throws: ExitCode(2)) { try command.run() }
    }
}

/// The importer's result for a folder, for the printing tests.
private enum MagicPlanImporterForTests {
    static func run(_ folder: URL) throws -> [AtelierStudio.MagicPlanImport.Found] {
        try AtelierStudio.MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
            .importPlan(at: folder).rooms
    }
}
