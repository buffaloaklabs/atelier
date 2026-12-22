import Foundation
import Testing

@testable import AtelierCore

/// Improve on a layout with ignored findings, and what the hill climb reads of them (decision 1409).
struct ImproveIgnoreTests {
    /// `variant` with the first finding of `rule` that passes `test` ignored, and its full report.
    static func ignoring(
        _ rule: RuleID, _ variant: String, where test: (RuleFinding) -> Bool = { _ in true }
    ) throws -> (room: PreparedRoom, layout: Layout, report: RuleReport, ignore: IgnoredFinding) {
        let (room, plain) = try LayoutImproverTests.input(variant)
        let ignore = try IgnoredReportTests.ignore(rule, in: room, plain, where: test)
        var layout = plain
        layout.ignoredFindings = [ignore]
        return (room, layout, RuleCatalog.standard.evaluate(prepared: room, layout: layout), ignore)
    }

    /// `report` holding only the finding `ignore` names, so nothing else the layout loses answers for it.
    static func only(_ ignore: IgnoredFinding, of report: RuleReport) throws -> RuleReport {
        var only = report
        only.findings = [try #require(report.finding(ignore.identity))]
        return only
    }

    @Test func improveDoesNotChaseAnIgnoredSoftFinding() throws {
        let (room, layout, before, ignore) = try Self.ignoring("lightingLayers", "no-lamps")
        #expect(before.finding(ignore.identity)?.status == .ignored)
        guard
            let improvement = LayoutImprover.improve(
                prepared: room, layout: layout, profile: nil, options: LayoutImproverTests.small)
        else { return }
        #expect(improvement.layout.ignoredFindings == [ignore])
        #expect(improvement.report.finding(ignore.identity)?.status == .ignored)
        #expect(improvement.report.ignores?.allSatisfy { $0.outcome == .ignored } == true)
    }

    /// A step draws its items from the findings that lower the score, never from one ignored.
    @Test func focusDoesNotReadAnIgnoredFinding() throws {
        let (room, layout, ignoring, ignore) = try Self.ignoring("lightingLayers", "no-lamps")
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout, ignores: .none)
        #expect(
            HillClimb.focus(layout.items, report: try Self.only(ignore, of: plain)).map(\.id) == ["reading-chair-1"])
        // Nothing left to raise, so every item is as good as another.
        #expect(HillClimb.focus(layout.items, report: try Self.only(ignore, of: ignoring)) == layout.items)
    }

    /// Nor from what pinches the walkway an ignored finding draws.
    @Test func pinchingDoesNotReadAnIgnoredFinding() throws {
        let (room, layout, ignoring, ignore) = try Self.ignoring("primaryWalkway", "chair-in-door-swing") {
            ($0.score ?? 1) < 1
        }
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout, ignores: .none)
        func pinching(_ report: RuleReport) throws -> Set<String> {
            HillClimb.pinching(
                layout.items, report: try Self.only(ignore, of: report), constants: room.constants)
        }
        #expect(try !pinching(plain).isEmpty)
        #expect(try pinching(ignoring).isEmpty)
    }

    /// A saturated finding pushed 1 cm further out stops a move, but not while it is ignored and the ignore covers it.
    @Test func worsensSaturatedLeavesIgnoredFindingsOut() throws {
        let (room, layout, _, ignore) = try Self.ignoring("conversationDistance", "chair-in-door-swing") {
            $0.score == 0
        }
        var farther = layout
        let index = try #require(farther.items.firstIndex { $0.id == "armchair-1" })
        farther.items[index].position.z -= 0.01
        func report(_ layout: Layout, _ ignores: IgnorePolicy) throws -> RuleReport {
            try Self.only(
                ignore, of: RuleCatalog.standard.evaluate(prepared: room, layout: layout, ignores: ignores))
        }
        #expect(try report(farther, .layout).findings.map(\.status) == [.ignored])
        #expect(
            try HillClimb.worsensSaturated(before: report(layout, .none), after: report(farther, .none)))
        #expect(
            try !HillClimb.worsensSaturated(before: report(layout, .layout), after: report(farther, .layout)))
        // Left out on each side alone.
        #expect(try !HillClimb.worsensSaturated(before: report(layout, .layout), after: report(farther, .none)))
        #expect(try !HillClimb.worsensSaturated(before: report(layout, .none), after: report(farther, .layout)))
    }
}
