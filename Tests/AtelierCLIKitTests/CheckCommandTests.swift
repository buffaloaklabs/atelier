import ArgumentParser
import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierCLIKit

struct CheckCommandTests {
    /// Runs `atelier check` and returns its exit status and what it printed, with dates in `timeZone`.
    private func check(
        _ arguments: [String], timeZone: String = "America/Los_Angeles"
    ) throws -> (status: Int32, output: String, errors: String) {
        var command = try CheckCommand.parse(arguments)
        command.fixturesRoot = fixturesRoot
        command.timeZone = try #require(TimeZone(identifier: timeZone))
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

    // MARK: - Ignored findings

    /// `chair-in-door-swing` with its door-swing failure ignored at 02:00 UTC on 2026-12-22, which is still the 21st in
    /// Los Angeles, its lounge chair moved `deeper` meters into the swing since.
    private func ignoredSwing(deeper: Double = 0) throws -> (layout: Layout, path: String) {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        let identity = try #require(report.findingIdentities[index])
        let ignoredAt = try Date("2026-12-22T02:00:00Z", strategy: .iso8601)
        layout.ignoredFindings = [
            try #require(
                IgnoredFinding(
                    report.findings[index], identity: identity, note: "we never use this door", at: ignoredAt))
        ]
        layout.schemaVersion = Layout.ignoredFindingsSchemaVersion
        let chair = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[chair].position.z -= deeper
        return (layout, try write(layout))
    }

    private func write(_ layout: Layout) throws -> String {
        let url = try temporaryDirectory().appendingPathComponent("layout.json")
        try ContractCoding.encoder.encode(layout).write(to: url)
        return url.path
    }

    @Test func anIgnoredFailureExitsZeroAndIsListed() throws {
        let path = try ignoredSwing().path
        let result = try check(["living-rect", path])
        #expect(result.status == 0)
        #expect(result.errors.isEmpty, "\(result.errors)")
        let lines = result.output.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("VALID · soft score "))
        #expect(lines[0].contains(" · 1 ignored, soft score 0.82 and INVALID without them · "), "\(lines[0])")
        #expect(
            result.output.hasSuffix(
                """

                Ignored:
                  doorSwingClear (Door swing clear): door-1 · armchair-1 — \(Length.feetAndInches(0.135)) reach into \
                the swing, ignored 2026-12-21
                      "we never use this door"

                """), "\(result.output)")
        #expect(result.output.contains("  Every hard rule passes but for what is ignored."))
        #expect(!result.output.contains("FAIL doorSwingClear"))
    }

    @Test func theIgnoredDayIsTheReadersOwn() throws {
        let path = try ignoredSwing().path
        #expect(try check(["living-rect", path], timeZone: "UTC").output.contains("ignored 2026-12-22"))
    }

    @Test func noIgnoresFlagChecksAsIfThereWereNone() throws {
        let path = try ignoredSwing().path
        let result = try check(["living-rect", path, "--no-ignores"])
        let fixture = try check(["living-rect", "chair-in-door-swing"])
        #expect(result.status == 1)
        #expect(result.output == fixture.output)
        let json = try check(["living-rect", path, "--no-ignores", "--json"])
        #expect(json.output == (try check(["living-rect", "chair-in-door-swing", "--json"]).output))
    }

    /// Without ignores the report says nothing of them, whatever the flag.
    @Test func aLayoutWithoutIgnoresPrintsAsBefore() throws {
        for arguments in [["living-rect", "chair-in-door-swing"], ["living-rect", "good", "--verbose"]] {
            let result = try check(arguments)
            #expect(!result.output.lowercased().contains("ignored"))
            #expect(!result.output.contains("without them"))
            #expect(result.output == (try check(arguments + ["--no-ignores"]).output))
        }
        let good = try check(["living-rect", "good"])
        #expect(good.output.contains("\n\nHard rules:\n  Every hard rule passes.\n\nSoft rules that lost score"))
    }

    @Test func aWorseFindingIsListedAndFails() throws {
        let path = try ignoredSwing(deeper: 0.08).path
        let result = try check(["living-rect", path])
        #expect(result.status == 1)
        #expect(result.output.contains(" · 0 ignored, soft score "), "\(result.output)")
        #expect(result.output.contains("  FAIL doorSwingClear (Door swing clear): "))
        #expect(
            result.output.contains(
                "\nIgnored:\n  Worse than when ignored: doorSwingClear (Door swing clear): door-1 · armchair-1 — it was "
                    + "\(Length.feetAndInches(0.135)) and is now \(Length.feetAndInches(0.215))\n"),
            "\(result.output)")
        #expect(!result.output.contains("we never use this door"))
    }

    @Test func jsonCarriesBothScores() throws {
        let path = try ignoredSwing().path
        let result = try check(["living-rect", path, "--json"])
        #expect(result.status == 0)
        let report = try ContractCoding.decoder.decode(RuleReport.self, from: Data(result.output.utf8))
        #expect(report.isValid)
        #expect(report.isValidWithoutIgnores == false)
        #expect(report.softScoreWithoutIgnores != nil)
        #expect(report.ignores?.map(\.outcome) == [.ignored])
    }

    @Test func verboseListsAnIgnoredFindingUnderItsRule() throws {
        let path = try ignoredSwing().path
        let result = try check(["living-rect", path, "--verbose"])
        #expect(
            result.output.contains(
                "  doorSwingClear  Door swing clear: ignored\n    ignored Lounge chair is in the swing of door-1.\n"),
            "\(result.output)")
        #expect(result.output.contains("\nIgnored:\n"))
    }

    /// An ignored soft rule has no score, and says why; a finding with no hit set is named by its subject alone, and
    /// one ignored without a note has no line for it.
    @Test func anIgnoredSoftRuleReadsIgnored() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        // A rule whose only applicable finding lost score, so ignoring it leaves the rule nothing to score.
        let index = try #require(
            report.findings.firstIndex { finding in
                finding.severity != .hard && finding.canBeIgnored
                    && report.findings.filter { $0.ruleID == finding.ruleID && $0.status != .notApplicable }.count == 1
            })
        let finding = report.findings[index]
        let identity = try #require(report.findingIdentities[index])
        layout.ignoredFindings = [
            try #require(
                IgnoredFinding(
                    finding, identity: identity,
                    problems: FindingProblems.problems(
                        of: finding, identity: identity, in: PreparedRoom(room), layout: layout),
                    note: nil, at: Date(timeIntervalSince1970: 0)))
        ]
        let name = RuleCatalog.displayName(of: finding.ruleID)
        let weight = ReportFormatter.number(try #require(finding.severity.weight))
        let path = try write(layout)
        let verbose = try check(["living-rect", path, "--verbose"]).output
        #expect(verbose.contains("  \(finding.ruleID)  \(name): ignored × weight \(weight), lost 0.00\n"), "\(verbose)")
        #expect(!verbose.contains("score n/a × weight \(weight), lost 0.00\n    ignored"))
        let brief = try check(["living-rect", path]).output
        #expect(!brief.contains("\n  \(finding.ruleID)  "), "\(brief)")
        #expect(brief.contains("\nIgnored:\n  \(finding.ruleID) (\(name)): "), "\(brief)")
        #expect(brief.hasSuffix("ignored 1969-12-31\n"), "\(brief)")
    }

    /// The whole report of a fixture layout with nothing ignored, as text.
    @Test func aReportWithoutIgnoresIsPinned() throws {
        let expected = """
            VALID · soft score 0.98 · Bed on the long wall (bedroom-rect-good) in Bedroom, rectangular (bedroom-rect)

            Hard rules:
              Every hard rule passes.

            Soft rules that lost score, most first:
              balance  Visual balance: score 0.64 × weight 1, lost 0.36
                pass (0.64) The furniture's center is 2′ 8½″ from the room's center, 0.15 (ideal at most 0.10) of its diagonal.
                    offset of the furniture's center: 0.15; ideal 0.00 to 0.10; acceptable 0.00 to 0.25
              frontIsOpen  Open in front: score 0.84 × weight 2, lost 0.31
                pass (0.81) Six-drawer dresser has 3′ 0″ (ideal at least 3′ 6″, 3′ 0″ scores 0.80) clear in front.
                    clear in front of dresser-1: 3′ 0″ (0.92 m); ideal at least 3′ 6″ (1.07 m); 0.8 at \
            3′ 0″ (0.91 m); acceptable at least 1′ 6″ (0.46 m)

            """
        #expect(try check(["bedroom-rect", "good"]).output == expected)
    }

    /// A floating sofa's `wallAnchoring`, deferred to the profile, came back worse: it stays deferred, and the block
    /// says how.
    @Test func aWorseDeferredFindingIsListedAndDoesNotFail() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "sofa-floating-awkward-gap")
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        let index = try #require(
            report.findings.firstIndex { $0.ruleID == "wallAnchoring" && $0.itemIDs == ["sofa-1"] && $0.canBeIgnored })
        let identity = try #require(report.findingIdentities[index])
        var ignore = try #require(
            IgnoredFinding(
                report.findings[index], identity: identity, note: nil, at: Date(timeIntervalSince1970: 0)))
        // Ignored when it scored in full, so it scores worse now.
        ignore.score = 1
        layout.ignoredFindings = [ignore]
        let result = try checkUnderPlaybook([
            "living-rect", try write(layout), "--profile", "classical-symmetry",
        ])
        #expect(result.status == 0)
        #expect(result.output.contains("DEFERRED wallAnchoring → floated (sofa-1)"), "\(result.output)")
        #expect(!result.output.contains("FAIL (0.00) \(report.findings[index].message)"), "\(result.output)")
        #expect(result.output.contains(" without deferrals · 0 ignored, soft score "), "\(result.output)")
        let name = RuleCatalog.displayName(of: "wallAnchoring")
        #expect(
            result.output.contains(
                "\nIgnored:\n  Worse than when ignored: wallAnchoring (\(name)): sofa-1 — it scored 1.00 and now scores "
            ),
            "\(result.output)")
    }
}
