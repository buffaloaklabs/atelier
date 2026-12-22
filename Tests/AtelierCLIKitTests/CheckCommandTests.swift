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
        #expect(result.output.hasPrefix("VALID · soft score 0.97"))
        #expect(result.errors.isEmpty)
    }

    @Test func checkBrokenLayoutExitsOneAndNamesTheRule() throws {
        let result = try check(["living-rect", "chair-in-door-swing"])
        #expect(result.status == 1)
        #expect(result.output.hasPrefix("INVALID · soft score 0.82"))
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

    /// The repository's shipped `Playbook/`.
    private static let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")

    /// Runs `atelier check` with the shipped playbook and an empty data directory, so the owner's override is never
    /// read.
    private func checkUnderPlaybook(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        let environment = CommandEnvironment(
            variables: ["ATELIER_PLAYBOOK_DIR": Self.shipped.path, "ATELIER_DATA_DIR": try temporaryDirectory().path],
            knownModels: [], resolveModel: { _ in throw ArgumentParser.ValidationError("no models in these tests") })
        return try CommandEnvironment.$current.withValue(environment) { try check(arguments) }
    }

    @Test func checkWithAProfileNamesEveryDeferral() throws {
        // `living-l-shaped/good` meets part of classical symmetry's `symmetry` target, so `balance` defers in part.
        let result = try checkUnderPlaybook([
            "living-l-shaped", "good", "--profile", "classical-symmetry",
        ])
        #expect(result.errors.isEmpty, "\(result.errors)")
        let header = try #require(result.output.split(separator: "\n").first)
        #expect(header.contains("profile classical-symmetry"), "\(header)")
        #expect(header.contains("without deferrals"), "\(header)")
        #expect(result.output.contains("DEFERRED balance → symmetry"), "\(result.output)")
        #expect(result.output.contains(", balance deferred "), "\(result.output)")

        let json = try checkUnderPlaybook([
            "living-l-shaped", "good", "--profile", "classical-symmetry", "--json",
        ])
        let report = try ContractCoding.decoder.decode(RuleReport.self, from: Data(json.output.utf8))
        #expect(report.profileID == "classical-symmetry")
        let deferrals = try #require(report.deferrals)
        #expect(!deferrals.isEmpty)
        #expect(report.softScoreWithoutDeferrals != nil)
        for deferral in deferrals {
            #expect(
                result.output.contains("DEFERRED \(deferral.ruleID) → \(deferral.dimension.rawValue)"), "\(deferral)")
        }
        let lines = result.output.split(separator: "\n").filter { $0.hasPrefix("DEFERRED") }
        #expect(lines.count == deferrals.count)
    }

    @Test func checkWithoutAProfilePrintsNoDeferral() throws {
        let result = try checkUnderPlaybook(["living-rect", "everything-on-one-side"])
        #expect(!result.output.contains("DEFERRED"))
        #expect(!result.output.contains("without deferrals"))
        let json = try checkUnderPlaybook(["living-rect", "everything-on-one-side", "--json"])
        #expect(!json.output.contains("deferr"))
    }

    @Test func checkReadsTheLayoutsProfileWhenNoneIsGiven() throws {
        var layout = try FixtureCatalog(root: fixturesRoot).layout(room: "living-l-shaped", variant: "good")
        layout.provenance.profileID = "classical-symmetry"
        let url = try temporaryDirectory().appendingPathComponent("layout.json")
        try ContractCoding.encoder.encode(layout).write(to: url)
        let result = try checkUnderPlaybook(["living-l-shaped", url.path])
        #expect(result.errors.isEmpty, "\(result.errors)")
        #expect(result.output.contains("profile classical-symmetry"), "\(result.output)")
        #expect(result.output.contains("DEFERRED balance → symmetry"))

        // A profile given on the command line wins over the layout's.
        let given = try checkUnderPlaybook(["living-l-shaped", url.path, "--profile", "mid-century-modern"])
        #expect(given.output.contains("profile mid-century-modern"), "\(given.output)")
        #expect(!given.output.contains("DEFERRED balance"))

        // A layout naming a profile that is not loaded is checked with none, and says so.
        layout.provenance.profileID = "no-such-profile"
        try ContractCoding.encoder.encode(layout).write(to: url)
        let unknown = try checkUnderPlaybook(["living-l-shaped", url.path])
        #expect(unknown.errors.contains("no-such-profile"), "\(unknown.errors)")
        #expect(!unknown.output.contains("without deferrals"))
    }

    @Test func checkWithAnUnknownProfileExitsTwo() throws {
        let result = try checkUnderPlaybook(["living-rect", "good", "--profile", "no-such-profile"])
        #expect(result.status == 2)
        #expect(result.errors.contains("no-such-profile"), "\(result.errors)")
        #expect(result.errors.contains("classical-symmetry"), "\(result.errors)")
        #expect(result.output.isEmpty)
    }

    /// A room with closets needs no flag: a dresser in one is checked where it stands (decision 1325).
    @Test func checkReportsAClosetItem() throws {
        let good = try check(["bedroom-closets", "dresser-in-walk-in"])
        #expect(good.status == 0 && good.output.hasPrefix("VALID"))
        #expect(!good.output.contains("FAIL"), "\(good.output)")

        let file = fixturesRoot.appendingPathComponent("layouts/bedroom-closets/dresser-in-walk-in.layout.json")
        var layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: file))
        let index = try #require(layout.items.firstIndex { $0.id == "dresser-2" })
        layout.items[index].position = Vec2(x: 1.55, z: -1.35)
        let moved = try temporaryDirectory().appendingPathComponent("moved.layout.json")
        defer { try? FileManager.default.removeItem(at: moved.deletingLastPathComponent()) }
        try ContractCoding.encoder.encode(layout).write(to: moved)
        let result = try check(["bedroom-closets", moved.path])
        #expect(result.status == 1)
        #expect(result.output.contains("In closet-2:"), "\(result.output)")
    }
}
