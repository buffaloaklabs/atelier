import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct SolveCommandTests {
    /// Runs `atelier solve` and returns its exit status and what it printed.
    private func solve(_ arguments: [String]) async throws -> (status: Int32, output: String, errors: String) {
        var command = try SolveCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        var output = ""
        var errors = ""
        do {
            try await command.run(output: &output, errors: &errors)
            return (0, output, errors)
        } catch let exit as ExitCode {
            return (exit.rawValue, output, errors)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func solveCommandWritesLayoutsReportsAndPlans() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try await solve([
            "office-small", "--intent", "office-small--video-calls", "--budget", "150", "--count", "2",
            "--workers", "2", "--output", directory.path, "--plans",
        ])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("#  soft  preferences  dropped  repaired  stepped"), "\(result.output)")
        #expect(result.output.contains("evaluations "), "\(result.output)")
        let layoutURL = directory.appendingPathComponent("layout-1.json")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
        let room = try FixtureCatalog(root: fixturesRoot).room("office-small")
        #expect(RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room)).isValid)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("layout-1.report.json").path))
        let plan = try String(contentsOf: directory.appendingPathComponent("layout-1.svg"), encoding: .utf8)
        #expect(plan.contains("<svg"))
    }

    @Test func solveCommandExitsOneWhenNothingFits() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intent = DesignIntent(
            zones: [ZoneIntent(id: "zone", purpose: .conversation)],
            items: [
                ItemIntent(
                    id: "sofa-1", kind: .sofa, zoneID: "zone", widthRange: LengthRange(min: 9, max: 9.5),
                    depthRange: LengthRange(min: 0.9, max: 1), heightRange: LengthRange(min: 0.8, max: 0.9),
                    required: true, isAnchor: true, mount: .floor)
            ],
            relationships: [.againstWall(item: "sofa-1", wallID: nil)], rationale: "Too wide for any wall.")
        let url = directory.appendingPathComponent("wide.intent.json")
        try ContractCoding.encoder.encode(intent).write(to: url)
        let output = directory.appendingPathComponent("out")
        let result = try await solve([
            "living-rect", "--intent", url.path, "--budget", "100", "--output", output.path,
        ])
        #expect(result.status == 1)
        #expect(result.output.contains("No layout."), "\(result.output)")
        #expect(result.output.contains("Unplaced sofa-1: No pose for sofa-1"), "\(result.output)")
        #expect(!FileManager.default.fileExists(atPath: output.appendingPathComponent("layout-1.json").path))
    }

    @Test func usageErrorsStillExitTwo() async throws {
        let unknownRoom = try await solve(["no-such-room", "--intent", "office-small--video-calls"])
        #expect(unknownRoom.status == 2)
        #expect(unknownRoom.errors.contains("No fixture named 'no-such-room'"), "\(unknownRoom.errors)")
        let unknownIntent = try await solve(["office-small", "--intent", "no-such-intent"])
        #expect(unknownIntent.status == 2)
        #expect(!unknownIntent.errors.isEmpty)
        for arguments in [
            ["office-small"], ["office-small", "--intent", "office-small--video-calls", "--count", "0"],
            ["office-small", "--intent", "office-small--video-calls", "--plans"],
            ["office-small", "--intent", "office-small--video-calls", "--seed", "minus-one"],
        ] {
            do {
                _ = try AtelierCommand.parseAsRoot(["solve"] + arguments)
                Issue.record("\(arguments) parsed")
            } catch {
                #expect(AtelierCommand.exitStatus(for: error) == 2, "\(arguments): \(error)")
            }
        }
    }
}
