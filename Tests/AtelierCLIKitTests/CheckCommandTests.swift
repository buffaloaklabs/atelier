import ArgumentParser
import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct CheckCommandTests {
    /// Runs `atelier check` and returns its exit status and what it printed.
    private func check(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        var command = try CheckCommand.parse(arguments)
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

    @Test func checkGoodLayoutExitsZero() throws {
        let result = try check(["living-rect", "good"])
        #expect(result.status == 0)
        #expect(result.output.hasPrefix("VALID · soft score 0.96"))
        #expect(result.errors.isEmpty)
    }

    @Test func checkBrokenLayoutExitsOneAndNamesTheRule() throws {
        let result = try check(["living-rect", "chair-in-door-swing"])
        #expect(result.status == 1)
        #expect(result.output.hasPrefix("INVALID · soft score 0.80"))
        #expect(result.output.contains("doorSwingClear"))
        #expect(result.output.contains("Lounge chair is in the swing of door-1."))
    }

    @Test func checkJSONOutputDecodesAsRuleReport() throws {
        let result = try check(["living-rect", "chair-in-door-swing", "--json"])
        #expect(result.status == 1)
        let report = try ContractCoding.decoder.decode(RuleReport.self, from: Data(result.output.utf8))
        #expect(!report.isValid)
        #expect(report.summaries.count == RuleCatalog.standard.rules.count)
    }

    @Test func unknownFixtureNameExitsTwoWithMessage() throws {
        let room = try check(["no-such-room", "good"])
        #expect(room.status == 2)
        #expect(room.errors.contains("No fixture named 'no-such-room'"))
        #expect(room.output.isEmpty)
        let layout = try check(["living-rect", "no-such-layout"])
        #expect(layout.status == 2)
        #expect(layout.errors.contains("living-rect/no-such-layout"))
    }

    @Test func usageErrorExitsTwo() async {
        // Through the real entry point, in a child process.
        await #expect(processExitsWith: .exitCode(2)) { await AtelierCommand.start(["check", "living-rect"]) }
        await #expect(processExitsWith: .exitCode(2)) {
            await AtelierCommand.start(["render", "living-rect", "--output", "a.jpg"])
        }
        await #expect(processExitsWith: .exitCode(2)) {
            await AtelierCommand.start(["eval", "run", "--models", "no-such-model"])
        }
        await #expect(processExitsWith: .success) { await AtelierCommand.start(["--help"]) }
        #expect(AtelierCommand.exitStatus(for: ExitCode(1)) == 1)
    }

    @Test func layoutForAnotherRoomExitsTwo() throws {
        let layout = fixturesRoot.appendingPathComponent("layouts/living-rect/good.layout.json").path
        let result = try check(["bedroom-rect", layout])
        #expect(result.status == 2)
        #expect(result.errors.contains("roomID"))
        #expect(result.output.isEmpty)
    }

    @Test func verboseListsEveryRule() throws {
        let brief = try check(["office-small", "good"])
        let verbose = try check(["office-small", "good", "--verbose"])
        for rule in RuleCatalog.standard.rules {
            #expect(verbose.output.contains(rule.id.rawValue), "\(rule.id)")
        }
        #expect(verbose.output.count > brief.output.count)
    }
}
