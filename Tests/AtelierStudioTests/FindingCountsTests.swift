import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A report's findings counted as the score ring draws them (decision 412).
struct FindingCountsTests {
    private func report(_ room: String, _ variant: String, mode: EvaluationMode = .full, profile: DesignProfile? = nil)
        throws -> RuleReport
    {
        let prepared = try PreparedRoom(fixtureCatalog.room(room))
        let layout = try fixtureCatalog.layout(room: room, variant: variant)
        return RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: mode, profile: profile)
    }

    @Test func countsLeaveOutNotApplicable() throws {
        let report = try report("living-rect", "good")
        let counts = FindingCounts(report: report)
        let applicable = report.findings.filter { $0.status != .notApplicable }.count
        #expect(report.findings.contains { $0.status == .notApplicable })
        #expect(counts.total == applicable)
    }

    @Test func aDeferredFindingCountsAsPassing() throws {
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let profile = try #require(playbook.profile(id: "eclectic-bohemian"))
        let report = try report("living-rect", "style-eclectic-bohemian", profile: profile)
        let deferred = report.findings.filter { $0.status == .deferred }.count
        #expect(deferred > 0)
        let passing = report.findings.filter { $0.status == .pass }.count
        #expect(FindingCounts(report: report).passing == passing + deferred)
    }

    @Test func scoresModeCountsMatchFull() throws {
        for variant in fixtureCatalog.layouts(forRoom: "living-rect") {
            let full = try report("living-rect", variant)
            let scores = try report("living-rect", variant, mode: .scores)
            #expect(FindingCounts(report: scores) == FindingCounts(report: full), "\(variant)")
        }
    }

    @Test func chairInDoorSwingIsOneHardTwoSoft() throws {
        let counts = FindingCounts(report: try report("living-rect", "chair-in-door-swing"))
        #expect(counts.hard == 1)
        #expect(counts.soft == 2)
    }

    @Test func countsKeepIgnoredApart() throws {
        let (room, plain, ignored) = try IgnoredFixture.ignoredSwing()
        let before = FindingCounts(report: IgnoredFixture.report(room, plain))
        let after = FindingCounts(report: IgnoredFixture.report(room, ignored))
        #expect(before.hard == 1 && before.ignored == 0)
        #expect(after.hard == 0 && after.ignored == 1)
        #expect(after.passing == before.passing && after.soft == before.soft)
        #expect(after.total == before.total - 1)
    }
}
