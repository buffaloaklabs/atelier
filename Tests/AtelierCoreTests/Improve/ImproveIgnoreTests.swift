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
        // This input and seed are known to improve; were the result `nil`, nothing here would test improve.
        let improvement = try #require(
            LayoutImprover.improve(
                prepared: room, layout: layout, profile: nil, options: LayoutImproverTests.small))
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

    /// A hill climb over every item of `layout`, as `LayoutImprover` sets it up.
    static func climber(_ layout: Layout, in room: PreparedRoom) -> HillClimb {
        HillClimb(
            search: SolverSearch(
                intent: LayoutImprover.intent(of: layout, fixed: []), kept: [], room: room,
                options: SolverOptions(workers: 1), workers: 1, provenance: layout.provenance))
    }

    /// Backing the chair 5 cm away makes the ignored distance worse, and scored again it raises the soft score: the
    /// move does not qualify.
    @Test func aMoveThatMakesAnIgnoredFindingWorseDoesNotQualify() throws {
        let (room, layout, _) = try RepairIgnoreTests.ignoredDistance(2.12)
        let (_, farther, _) = try RepairIgnoreTests.ignoredDistance(2.17)
        let climber = Self.climber(layout, in: room)
        func qualifies(_ ignores: IgnorePolicy) -> (Bool, RuleReport, RuleReport) {
            let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores, ignores: ignores)
            var after = RuleCatalog.standard.evaluate(prepared: room, layout: farther, mode: .scores, ignores: ignores)
            // Without ignores the same reports, given the gain, qualify: nothing else about the move stops it.
            if case .none = ignores { after.softScore = before.softScore + 0.02 }
            return (
                climber.qualifies(after, score: after.softScore, over: before, score: before.softScore), before, after
            )
        }
        let (kept, before, after) = qualifies(.layout)
        #expect(before.ignores?.map(\.outcome) == [.ignored])
        #expect(after.ignores?.map(\.outcome) == [.worse])
        #expect(after.isValid)
        #expect(after.softScore > before.softScore + HillClimb.minimumGain)
        #expect(!kept)
        #expect(qualifies(.none).0)
    }

    /// The chair stands where 1 mm more makes the ignored distance worse, so the score jumps under a wiggle. The
    /// best-scoring step is away from the sofa, past the jump; the one taken leaves the finding ignored. The acceptable
    /// distance is stretched for the test, so that the finding still scores high past the jump and is marked down 5 cm
    /// nearer.
    @Test func aSteadyStepMakesNoIgnoredFindingWorse() throws {
        var constants = RuleConstants.standard
        constants.conversationDistanceAcceptable = 0.91...4.0
        let (room, layout, ignore) = try RepairIgnoreTests.ignoredDistance(
            2.2245, accepted: 2.2, constants: constants)
        let climber = Self.climber(layout, in: room)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores)
        #expect(report.finding(ignore.identity)?.status == .ignored)
        #expect(climber.fragile(layout, score: report.softScore, items: ["armchair-1"]).0)
        let steady = climber.steady(
            layout, report: report, items: ["armchair-1"], recheck: ["armchair-1"], evaluationLimit: 2000)
        #expect(steady.stepped == ["armchair-1"], "\(steady.unsteady)")
        #expect(steady.report.finding(ignore.identity)?.status == .ignored)
        let (_, past, _) = try RepairIgnoreTests.ignoredDistance(2.2345, accepted: 2.2, constants: constants)
        let worse = RuleCatalog.standard.evaluate(prepared: room, layout: past, mode: .scores)
        #expect(worse.isValid && worse.ignores?.map(\.outcome) == [.worse])
        #expect(worse.softScore > steady.report.softScore)
    }

    /// Only an ignore in force before counts: one already worse, one with no record, and a layout without ignores do not.
    @Test func onlyAnIgnoreInForceCanBeWorsened() {
        func ignore(_ outcome: RuleIgnore.Outcome, _ item: String = "sofa-1") -> RuleIgnore {
            let identity = FindingIdentity(
                ruleID: "wallAnchoring", key: "sofaAgainstWall", itemIDs: [item], openingIDs: [], featureIDs: [])
            return RuleIgnore(identity: identity, outcome: outcome, score: 0.5)
        }
        #expect(IgnoredFindings.worsened(before: [ignore(.ignored)], after: [ignore(.worse)]) == ignore(.worse))
        #expect(IgnoredFindings.worsened(before: [ignore(.ignored)], after: [ignore(.ignored)]) == nil)
        #expect(IgnoredFindings.worsened(before: [ignore(.ignored)], after: []) == nil)
        #expect(IgnoredFindings.worsened(before: [ignore(.worse)], after: [ignore(.worse)]) == nil)
        #expect(IgnoredFindings.worsened(before: [ignore(.ignored, "sofa-2")], after: [ignore(.worse)]) == nil)
        #expect(IgnoredFindings.worsened(before: [], after: [ignore(.worse)]) == nil)
        #expect(IgnoredFindings.worsened(before: nil, after: nil) == nil)
    }
}
