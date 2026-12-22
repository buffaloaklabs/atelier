import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct ReportDeltaTests {
    private func report(_ variant: String) throws -> RuleReport {
        let room = try fixtureCatalog.room("living-rect")
        return RuleCatalog.standard.evaluate(
            room: room, layout: try fixtureCatalog.layout(room: "living-rect", variant: variant))
    }

    private func isSorted(_ delta: ReportDelta) -> Bool {
        zip(delta.findings, delta.findings.dropFirst()).allSatisfy { $0.change <= $1.change }
    }

    @Test func identicalReportsChangeNothing() throws {
        let good = try report("good")
        let delta = ReportDelta(before: good, after: good)
        #expect(delta.findings.count == good.findings.count)
        #expect(delta.findings.allSatisfy { $0.change == .unchanged })
        #expect(delta.changed.isEmpty)
        #expect(delta.scoreBefore == good.softScore && delta.scoreAfter == good.softScore)
        #expect(delta.validBefore && delta.validAfter)
    }

    @Test func aNewHardFailureComesFirst() throws {
        let delta = ReportDelta(before: try report("good"), after: try report("walkway-20-inches"))
        let first = try #require(delta.findings.first)
        #expect(first.change == .newHardFailure)
        #expect(first.after?.status == .fail && first.before?.status != .fail)
        #expect(delta.validBefore && !delta.validAfter)
        #expect(isSorted(delta))
        #expect(!delta.changed.isEmpty && delta.changed.allSatisfy { $0.change != .unchanged })
    }

    @Test func reversingThePairFixesIt() throws {
        let good = try report("good")
        let broken = try report("walkway-20-inches")
        let failure = try #require(ReportDelta(before: good, after: broken).findings.first)
        let reversed = ReportDelta(before: broken, after: good)
        let fixed = try #require(reversed.findings.first { $0.before == failure.after })
        #expect(fixed.change == .fixed)
        #expect(!reversed.validBefore && reversed.validAfter)
        #expect(isSorted(reversed))
    }

    @Test func softChangesAreSortedLargestFirst() throws {
        let delta = ReportDelta(before: try report("good"), after: try report("everything-on-one-side"))
        #expect(isSorted(delta))
        #expect(delta.findings.filter { $0.change == .worse || $0.change == .newSoftFailure }.count >= 2)
        for change in [ReportDelta.Change.worse, .better] {
            let sizes = delta.findings.filter { $0.change == change }.map {
                abs(($0.after?.score ?? 0) - ($0.before?.score ?? 0))
            }
            #expect(zip(sizes, sizes.dropFirst()).allSatisfy { $0 >= $1 })
        }
    }

    @Test func aFindingOnOneSideOnlyCountsAsPassingOnTheOther() throws {
        let good = try report("good")
        var before = good
        let failing = try #require(good.findings.first { $0.severity == .hard })
        var removed = failing
        removed.itemIDs = ["nothing-here"]
        removed.status = .fail
        before.findings.append(removed)
        let delta = ReportDelta(before: before, after: good)
        #expect(delta.findings.contains { $0.change == .fixed && $0.after == nil && $0.before == removed })
    }

    // MARK: Ignored findings (decision 1412)

    @Test func ignoringIsNotAFix() throws {
        let (room, plain, ignored) = try IgnoredFixture.ignoredSwing()
        let failing = IgnoredFixture.report(room, plain)
        let accepted = IgnoredFixture.report(room, ignored)
        let ignoring = ReportDelta(before: failing, after: accepted)
        #expect(ignoring.changed.isEmpty)
        #expect(!ignoring.validBefore && ignoring.validAfter)
        let restoring = ReportDelta(before: accepted, after: failing)
        #expect(restoring.changed.isEmpty)
        #expect(restoring.validBefore && !restoring.validAfter)
    }

    /// An edit that makes an ignored finding worse brings back a failure, unlike restoring it.
    @Test func anIgnoredFindingThatGotWorseIsANewFailure() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let moved = try IgnoredFixture.movingChair(ignored, z: -0.08)
        let delta = ReportDelta(
            before: IgnoredFixture.report(room, ignored), after: IgnoredFixture.report(room, moved))
        let first = try #require(delta.findings.first)
        #expect(first.change == .newHardFailure)
        #expect(first.after?.ruleID == "doorSwingClear" && first.before?.status == .ignored)
    }
}
