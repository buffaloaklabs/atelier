import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct BenchCommandTests {
    /// Runs `atelier bench` and returns its exit status and what it printed.
    private func bench(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        var command = try BenchCommand.parse(arguments)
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

    @Test func benchPrintsMeanMinimumAndMaximum() throws {
        let result = try bench(["living-rect", "good", "--runs", "2", "--warm-up", "0"])
        #expect(result.status == 0)
        #expect(result.errors.isEmpty)
        let pattern = /mean ([0-9.]+) ms · minimum ([0-9.]+) ms · maximum ([0-9.]+) ms/
        let numbers = try #require(try pattern.firstMatch(in: result.output))
        let mean = try #require(Double(numbers.1))
        let minimum = try #require(Double(numbers.2))
        let maximum = try #require(Double(numbers.3))
        #expect(minimum > 0)
        #expect(minimum <= mean + 1e-9 && mean <= maximum + 1e-9, "\(result.output)")
        #expect(result.output.contains("2 runs after 0 warm-up"))
    }

    @Test func benchExitsTwoOnAnUnknownRoom() throws {
        let result = try bench(["no-such-room", "good"])
        #expect(result.status == 2)
        #expect(result.errors.contains("No fixture named 'no-such-room'"))
        #expect(result.output.isEmpty)
    }

    @Test(arguments: ["full", "hard-only", "first-hard-failure", "scores"])
    func benchRunsEachModeWithAndWithoutAPreparedRoom(mode: String) throws {
        for prepared in [false, true] {
            let arguments = ["living-rect", "good", "--runs", "1", "--warm-up", "0", "--mode", mode]
            let result = try bench(arguments + (prepared ? ["--prepared"] : []))
            #expect(result.status == 0, "\(mode) \(prepared): \(result.errors)")
            #expect(result.output.contains("mode \(mode)"), "\(result.output)")
            #expect(result.output.contains(prepared ? "prepared room" : "room prepared each run"), "\(result.output)")
        }
    }

    @Test func benchRejectsAnUnknownMode() {
        #expect(throws: (any Error).self) { try BenchCommand.parse(["living-rect", "good", "--mode", "fast"]) }
    }

    @Test func benchRejectsZeroRuns() {
        #expect(throws: (any Error).self) { try BenchCommand.parse(["living-rect", "good", "--runs", "0"]) }
    }

    @Test func benchDragsAnItem() throws {
        let result = try bench(["living-rect", "good", "--drag", "armchair-1", "--runs", "3", "--warm-up", "0"])
        #expect(result.status == 0, "\(result.errors)")
        #expect(result.output.contains("dragging armchair-1"))
        #expect(result.output.contains("prepared room"))  // --drag implies --prepared
    }

    @Test func benchDragWithSceneSaysSo() throws {
        let result = try bench([
            "living-rect", "good", "--drag", "armchair-1", "--scene", "--runs", "2", "--warm-up", "0",
        ])
        #expect(result.status == 0)
        #expect(result.output.contains("with plan scene"))
    }

    /// The studio's own drawing of a drag (decision 2127), which only a scene has.
    @Test func benchDrawsTheBlueprintLookOnlyWithAScene() throws {
        let arguments = ["living-rect", "good", "--drag", "armchair-1", "--look", "blueprint", "--runs", "1"]
        #expect(try bench(arguments + ["--scene", "--warm-up", "0"]).status == 0)
        #expect(throws: (any Error).self) { try BenchCommand.parse(arguments).validate() }
    }

    @Test func benchExitsTwoOnAnUnknownDragItem() throws {
        let result = try bench(["living-rect", "good", "--drag", "no-such-item"])
        #expect(result.status == 2)
        #expect(result.errors.contains("names 'no-such-item', which is not in the layout"))
    }

    @Test func benchSceneNeedsDrag() throws {
        #expect(throws: (any Error).self) { try BenchCommand.parse(["living-rect", "good", "--scene"]).validate() }
    }
}
