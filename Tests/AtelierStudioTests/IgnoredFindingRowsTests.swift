import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `living-rect` layouts with findings ignored, for the studio's tests.
enum IgnoredFixture {
    /// 2026-12-21 at 20:00 UTC.
    static let date = Date(timeIntervalSince1970: 1_797_883_200)

    static func livingRect(_ variant: String) throws -> (room: PreparedRoom, layout: Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: variant)
        )
    }

    static func report(_ room: PreparedRoom, _ layout: Layout) -> RuleReport {
        RuleCatalog.standard.evaluate(prepared: room, layout: layout)
    }

    /// An ignore of `rule`'s first finding in `layout` that can be ignored.
    static func ignore(_ rule: RuleID, in room: PreparedRoom, _ layout: Layout, note: String? = nil) throws
        -> IgnoredFinding
    {
        let report = report(room, layout)
        let index = try #require(report.findings.firstIndex { $0.ruleID == rule && $0.canBeIgnored })
        let identity = try #require(report.findingIdentities[index])
        let problems = FindingProblems.problems(
            of: report.findings[index], identity: identity, in: room, layout: layout)
        return try #require(
            IgnoredFinding(report.findings[index], identity: identity, problems: problems, note: note, at: date))
    }

    /// `chair-in-door-swing` with its door-swing failure ignored.
    static func ignoredSwing() throws -> (room: PreparedRoom, plain: Layout, ignored: Layout) {
        let (room, plain) = try livingRect("chair-in-door-swing")
        var ignored = plain
        ignored.ignoredFindings = [try ignore("doorSwingClear", in: room, plain)]
        return (room, plain, ignored)
    }

    /// `layout` with `armchair-1` moved by (`x`, `z`) meters.
    static func movingChair(_ layout: Layout, x: Double = 0, z: Double = 0) throws -> Layout {
        var moved = layout
        let index = try #require(moved.items.firstIndex { $0.id == "armchair-1" })
        moved.items[index].position.x += x
        moved.items[index].position.z += z
        return moved
    }
}

/// The Ignored group's rows and words (decision 1412).
struct IgnoredFindingRowsTests {
    private let utc = TimeZone(identifier: "UTC")!

    @Test func rowsListWhatIsInForceThenWhatIsDormant() throws {
        let (room, plain) = try IgnoredFixture.livingRect("chair-in-door-swing")
        let swing = try IgnoredFixture.ignore("doorSwingClear", in: room, plain)
        let report = IgnoredFixture.report(room, plain)
        // A soft finding later in the report than the door swing.
        let softIndex = try #require(
            report.findings.firstIndex { $0.severity != .hard && $0.canBeIgnored && $0.status != .deferred })
        let softIdentity = try #require(report.findingIdentities[softIndex])
        let soft = try #require(
            IgnoredFinding(
                report.findings[softIndex], identity: softIdentity,
                problems: FindingProblems.problems(
                    of: report.findings[softIndex], identity: softIdentity, in: room, layout: plain),
                note: nil, at: IgnoredFixture.date))
        var first = swing
        first.identity.openingIDs = ["no-such-door-2"]
        var second = swing
        second.identity.openingIDs = ["no-such-door-1"]
        var layout = plain
        layout.ignoredFindings = [first, soft, second, swing]

        let rows = IgnoredFindingRows.rows(layout: layout, report: IgnoredFixture.report(room, layout))
        #expect(rows.map(\.id) == [swing, soft, first, second].map(\.identity))
        #expect(rows.map(\.ignore) == [swing, soft, first, second])
        #expect(rows.map(\.state) == [.ignored, .ignored, .dormant, .dormant])
        #expect(rows.map { $0.finding?.status } == [.ignored, .ignored, nil, nil])
    }

    @Test func aLayoutWithoutIgnoresHasNoRows() throws {
        let (room, plain) = try IgnoredFixture.livingRect("chair-in-door-swing")
        #expect(IgnoredFindingRows.rows(layout: plain, report: IgnoredFixture.report(room, plain)).isEmpty)
    }

    @Test func aWorseIgnoreIsListedWithItsReason() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let moved = try IgnoredFixture.movingChair(ignored, z: -0.08)
        let report = IgnoredFixture.report(room, moved)
        let row = try #require(IgnoredFindingRows.rows(layout: moved, report: report).first)
        let reason = try #require(report.ignores?.first?.reason)
        #expect(row.state == .worse(reason))
        #expect(reason.hasPrefix("it was "))
        // It also stands among the failures.
        #expect(row.finding?.status == .fail)
        // The value it has now, not the one it was ignored at.
        let now = try #require(row.finding?.measurements.first { $0.key == row.id.key })
        #expect(
            IgnoredFindingText.detail(row, timeZone: utc)
                == "\(FindingText.value(now)) reach into the swing · ignored Dec 21")
    }

    @Test func anIgnoreWhoseItemMovedAwayIsDormant() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let good = try IgnoredFixture.livingRect("good").layout
        let clear = try #require(good.item("armchair-1")).position
        var moved = ignored
        let index = try #require(moved.items.firstIndex { $0.id == "armchair-1" })
        moved.items[index].position = clear
        let rows = IgnoredFindingRows.rows(layout: moved, report: IgnoredFixture.report(room, moved))
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.state == .dormant && row.finding == nil)
        #expect(IgnoredFindingText.detail(row) == "Not happening now")
    }

    @Test func detailGivesTheValueAndTheDayInTheZoneAsked() throws {
        let (room, _, ignored) = try IgnoredFixture.ignoredSwing()
        let row = try #require(
            IgnoredFindingRows.rows(layout: ignored, report: IgnoredFixture.report(room, ignored)).first)
        #expect(
            IgnoredFindingText.detail(row, timeZone: utc) == "0′ 5½″ reach into the swing · ignored Dec 21")
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        #expect(IgnoredFindingText.detail(row, timeZone: tokyo).hasSuffix("ignored Dec 22"))
    }

    @Test func detailOfAFindingWithNoMeasurementIsItsDay() {
        let identity = FindingIdentity(
            ruleID: "deadZone", key: "", itemIDs: [], openingIDs: [], featureIDs: [])
        let row = IgnoredFindingRow(
            ignore: IgnoredFinding(identity: identity, ignoredAt: IgnoredFixture.date),
            finding: RuleFinding(
                ruleID: "deadZone", status: .ignored, severity: .soft(weight: 1), score: 0.5, message: ""),
            state: .ignored)
        #expect(IgnoredFindingText.detail(row, timeZone: utc) == "Ignored Dec 21")
    }

    @Test func subjectNamesTheSubjectThenWhatWasInTheWay() throws {
        let (_, _, ignored) = try IgnoredFixture.ignoredSwing()
        var ignore = try #require(ignored.ignoredFindings?.first)
        #expect(IgnoredFindingText.subject(ignore) == "door-1 · armchair-1")
        ignore.acceptedItemIDs = ["armchair-1", "plant-2"]
        #expect(IgnoredFindingText.subject(ignore) == "door-1 · armchair-1, plant-2")
        ignore.identity.openingIDs = []
        #expect(IgnoredFindingText.subject(ignore) == "Whole layout · armchair-1, plant-2")
        ignore.acceptedItemIDs = []
        #expect(IgnoredFindingText.subject(ignore) == "Whole layout")
    }

    @Test func ringLineIsNilAtZero() {
        #expect(IgnoredFindingText.ringLine(count: 0) == nil)
    }

    @Test func ringLineCounts() {
        #expect(IgnoredFindingText.ringLine(count: 1) == "1 ignored")
        #expect(IgnoredFindingText.ringLine(count: 2) == "2 ignored")
        #expect(IgnoredFindingText.groupTitle(count: 2) == "Ignored (2)")
    }

    @Test func popoverTitleNamesTheRuleAndSubject() throws {
        let (room, plain) = try IgnoredFixture.livingRect("chair-in-door-swing")
        let swing = try #require(
            IgnoredFixture.report(room, plain).findings.first { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        // The chair in the way is not the subject.
        #expect(swing.itemIDs == ["armchair-1"])
        #expect(IgnoredFindingText.popoverTitle(swing) == "Ignore Door swing clear for door-1?")
        let whole = RuleFinding(
            ruleID: "deadZone", status: .fail, severity: .soft(weight: 1), score: 0, message: "")
        #expect(
            IgnoredFindingText.popoverTitle(whole)
                == "Ignore \(RuleCatalog.displayName(of: "deadZone")) for the whole layout?")
    }

    @Test func aFindingThatLosesSomethingCanBeIgnoredOnce() throws {
        let (room, plain, ignored) = try IgnoredFixture.ignoredSwing()
        let findings = IgnoredFixture.report(room, plain).findings
        let failing = try #require(findings.first { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        #expect(IgnoredFindingText.canIgnore(failing))
        let passing = try #require(findings.first { $0.severity == .hard && $0.status == .pass })
        #expect(!IgnoredFindingText.canIgnore(passing))
        var markedDown = RuleFinding(
            ruleID: "primaryWalkway", status: .pass, severity: .soft(weight: 1), score: 0.5, message: "")
        #expect(IgnoredFindingText.canIgnore(markedDown))
        markedDown.score = 1
        #expect(!IgnoredFindingText.canIgnore(markedDown))
        let already = try #require(IgnoredFixture.report(room, ignored).findings.first { $0.status == .ignored })
        #expect(!IgnoredFindingText.canIgnore(already))
    }
}
