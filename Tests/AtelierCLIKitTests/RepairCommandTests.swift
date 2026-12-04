import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct RepairCommandTests {
    /// Runs `atelier repair` and returns its exit status and what it printed.
    private func repair(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        var command = try RepairCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        do {
            try command.run(output: &output, errors: &errors)
            return (0, output, errors)
        } catch let exit as ExitCode {
            return (exit.rawValue, output, errors)
        }
    }

    @Test func repairCommandPrintsTheLog() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let layoutURL = directory.appendingPathComponent("repaired.layout.json")
        let planURL = directory.appendingPathComponent("repaired.svg")
        let result = try repair([
            "living-rect", "sofa-through-wall", "--output", layoutURL.path, "--plan", planURL.path,
        ])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("sofa-1 shifted 0′ 4″, turned 0°: Moved 0′ 4″"), "\(result.output)")
        #expect(result.output.contains("soft score 0.86 → 0.97"), "\(result.output)")
        #expect(!result.output.contains("tv-stand-1"), "\(result.output)")
        let repaired = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
        let room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        #expect(RuleCatalog.standard.evaluate(room: room, layout: try repaired.validated(in: room)).isValid)
        #expect(try String(contentsOf: planURL, encoding: .utf8).contains("<svg"))
    }

    /// The final review's I1: a kept repair names every soft finding it lowered, with both scores.
    @Test func repairCommandNamesTheSoftFindingsItLowered() throws {
        let result = try repair(["living-narrow", "walkway-50-cm"])
        #expect(result.status == 0, "\(result.errors)")
        let lines = result.output.split(separator: "\n").map(String.init)
        #expect(
            lines.suffix(3) == [
                "lowered coffeeTableGap (sofa-1, coffee-table-1) 1.00 → 0.83", "lowered balance 0.85 → 0.84",
                "soft score 0.85 → 0.85",
            ], "\(result.output)")
    }

    @Test func repairCommandExitsOneWhenRejected() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "chair-in-door-swing")
        for index in layout.items.indices where layout.items[index].id == "armchair-1" {
            layout.items[index].locked = true
            layout.items[index].placedBy = .user
        }
        let url = directory.appendingPathComponent("locked.layout.json")
        try ContractCoding.encoder.encode(layout).write(to: url)
        let output = directory.appendingPathComponent("never.layout.json")
        let result = try repair(["living-rect", url.path, "--output", output.path])
        #expect(result.status == 1)
        #expect(result.output.contains("Rejected (lockedItem"), "\(result.output)")
        #expect(result.output.contains("armchair-1"), "\(result.output)")
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func theCommandsJudgeOneCandidatePerProcessor() throws {
        let processors = max(ProcessInfo.processInfo.activeProcessorCount, 1)
        #expect(try RepairCommand.parse(["living-rect", "good"]).options.batchSize == processors)
        #expect(try EvalCommand.Repair.parse(["run"]).options.batchSize == processors)
    }

    @Test func repairCommandExitsTwoOnAnUnknownRoom() throws {
        let result = try repair(["no-such-room", "good"])
        #expect(result.status == 2)
        #expect(result.errors.contains("No fixture named 'no-such-room'"))
        #expect(result.output.isEmpty)
    }

    @Test func noSnapLeavesTurnsAlone() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-rect", variant: "good")
        for index in layout.items.indices where layout.items[index].id == "reading-chair-1" {
            layout.items[index].yawDegrees = 95
        }
        let url = directory.appendingPathComponent("turned.layout.json")
        try ContractCoding.encoder.encode(layout).write(to: url)
        let snapped = try repair(["living-rect", url.path])
        #expect(snapped.status == 0)
        #expect(snapped.output.contains("reading-chair-1 snapped 0′ 0″, turned -5°"), "\(snapped.output)")
        let unsnapped = try repair(["living-rect", url.path, "--no-snap"])
        #expect(unsnapped.status == 0)
        #expect(unsnapped.output.contains("Nothing to repair"), "\(unsnapped.output)")
    }
}
