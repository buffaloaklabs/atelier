import Foundation
import Testing

@testable import AtelierCore

/// The four rule changes of 2026-12-02: `seatSidesClear`, `sofaBackToEntry`, `ceilingLightCentered` and the bench at a
/// bed's foot (`FootBench`, read by `bedSideAccess` and the access points). Each reading has no step under the moves
/// the solver's wiggle makes (1 mm along x or z, 0.1° of turn).
struct FourRulesTests {
    /// The fixture layout with the item `id` changed by `change`.
    static func layout(_ room: String, _ variant: String, _ id: String, _ change: (inout PlacedItem) -> Void) throws
        -> (Room, Layout)
    {
        let validRoom = try fixtureCatalog.room(room)
        var layout = try fixtureCatalog.layout(room: room, variant: variant)
        let index = try #require(layout.items.firstIndex { $0.id == id })
        change(&layout.items[index])
        return (validRoom, layout)
    }

    /// The rule's score as a report gives it (`0.75 × worst + 0.25 × mean`), or `nil` when it does not apply.
    static func score(_ rule: any DesignRule, _ room: Room, _ layout: Layout) -> Double? {
        let findings = rule.evaluate(RuleContext(room: room, layout: layout)).filter { $0.status != .notApplicable }
        let scores = findings.compactMap(\.score)
        guard let worst = scores.min() else { return nil }
        return 0.75 * worst + 0.25 * scores.reduce(0, +) / Double(scores.count)
    }

    /// The largest change in `rule`'s score between neighboring steps of `steps` changes to item `id`.
    static func largestStep(
        _ rule: any DesignRule, _ room: String, _ variant: String, _ id: String, steps: Int,
        _ change: (inout PlacedItem, Int) -> Void
    ) throws -> Double {
        var previous: Double?
        var largest = 0.0
        for step in 0...steps {
            let (validRoom, layout) = try Self.layout(room, variant, id) { change(&$0, step) }
            let score = Self.score(rule, validRoom, layout) ?? 1
            if let previous { largest = max(largest, abs(score - previous)) }
            previous = score
        }
        return largest
    }

    // MARK: seatSidesClear

    @Test func aChairAgainstACoffeeTableScoresZero() throws {
        let finding = try #require(
            try fixtureReport("living-rect", "armchair-against-coffee-table").findings("seatSidesClear")
                .first { $0.itemIDs == ["armchair-1"] })
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.measurements.first?.key == "sideGap" && finding.measurements.first?.value == 0)
    }

    @Test func theGoodLivingRoomsSeatsAreClear() throws {
        let findings = try fixtureReport("living-rect", "good").findings("seatSidesClear")
        #expect(findings.count == 3 && findings.allSatisfy { $0.score == 1 }, "\(findings.map(\.message))")
    }

    /// Sliding the chair out from the table's end, and along it past the table's corner, in 1 mm steps.
    @Test func theSideReadingHasNoStep() throws {
        let rule = SeatSidesClearRule()
        let out = try Self.largestStep(rule, "living-rect", "armchair-against-coffee-table", "armchair-1", steps: 400) {
            item, step in item.position.x += Double(step) * 0.001
        }
        #expect(out <= 0.003 + 1e-9, "\(out)")
        let along = try Self.largestStep(
            rule, "living-rect", "armchair-against-coffee-table", "armchair-1", steps: 500
        ) { item, step in
            item.position.x += 0.05
            item.position.z -= Double(step) * 0.001
        }
        #expect(along <= 0.011, "\(along)")
        let turned = try Self.largestStep(
            rule, "living-rect", "armchair-against-coffee-table", "armchair-1", steps: 100
        ) { item, step in
            item.position.x += 0.05
            item.yawDegrees = 180 + Double(step) * 0.1
        }
        #expect(turned <= 0.02, "\(turned)")
    }

    @Test func aSideTableBesideASeatIsNotJudged() throws {
        let (room, layout) = try Self.layout("living-rect", "armchair-against-coffee-table", "coffee-table-1") {
            $0.kind = .sideTable
        }
        #expect(Self.score(SeatSidesClearRule(), room, layout) == nil)
    }

    // MARK: sofaBackToEntry

    @Test func aSofaWithItsBackToTheDoorScoresZero() throws {
        let finding = try #require(
            try fixtureReport("living-rect", "sofa-back-to-door").findings("sofaBackToEntry").first)
        #expect(finding.itemIDs == ["sofa-1"] && finding.openingIDs == ["door-1"] && finding.score == 0)
        #expect(isClose(try #require(finding.measurements.first).value, 0.30, within: 1e-6))
    }

    /// Sliding the sofa away from the door, and sideways until the door's approach no longer lies behind it.
    @Test func theBackReadingHasNoStep() throws {
        let rule = SofaBackToEntryRule()
        let away = try Self.largestStep(rule, "living-rect", "sofa-back-to-door", "sofa-1", steps: 700) {
            item, step in item.position.z += Double(step) * 0.001
        }
        #expect(away <= 0.007 + 1e-9, "\(away)")
        let aside = try Self.largestStep(rule, "living-rect", "sofa-back-to-door", "sofa-1", steps: 900) {
            item, step in item.position.x -= Double(step) * 0.001
        }
        #expect(aside <= 0.011, "\(aside)")
    }

    @Test func aConsoleBehindTheSofaScreensIt() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "sofa-back-to-door")
        // A 1.8 m console against the sofa's back, across the door's approach (x 3.06 to 3.97).
        layout.items.append(
            makeItem(
                id: "console-1", kind: .consoleTable, size: ItemSize(width: 1.8, depth: 0.28, height: 0.75),
                position: Vec2(x: 3.1, z: 1.06 - 0.141), yawDegrees: 180))
        let finding = try #require(
            SofaBackToEntryRule().evaluate(RuleContext(room: room, layout: layout)).first)
        #expect(finding.score == 1, "\(finding.message)")
    }

    @Test func aSofaInAGroupIsLeftToGroupOpensToEntry() throws {
        let (room, layout) = try Self.layout("living-rect", "sofa-back-to-door", "reading-chair-1") {
            $0.zoneID = "media"
        }
        #expect(Self.score(SofaBackToEntryRule(), room, layout) == nil)
    }

    // MARK: ceilingLightCentered

    @Test func aLightOffEverythingScoresZero() throws {
        let finding = try #require(
            try fixtureReport("living-rect", "ceiling-light-off-center").findings("ceilingLightCentered").first)
        #expect(finding.score == 0 && finding.itemIDs == ["ceiling-light-1"])
    }

    @Test func aPendantOverTheDiningTableIsCentered() throws {
        let findings = try fixtureReport("dining-rect", "good").findings("ceilingLightCentered")
        #expect(findings.allSatisfy { $0.score == 1 }, "\(findings.map(\.message))")
        let report = try fixtureReport("living-dining-open", "good")
        let table = try #require(
            report.findings("ceilingLightCentered").first { $0.measurements.first?.key == "tableAcross" })
        #expect(table.score == 1, "\(table.message)")
    }

    /// Moving the light from over the media group to the reading corner and to the door, in 1 mm steps: the best of
    /// the readings changes without a step as it passes from one to another.
    @Test func theLightReadingHasNoStep() throws {
        let rule = CeilingLightCenteredRule()
        let across = try Self.largestStep(rule, "living-rect", "good", "ceiling-light-1", steps: 1600) {
            item, step in
            item.position.x = 2.135 - Double(step) * 0.001
            item.position.z = 2.44 - Double(step) * 0.001
        }
        #expect(across <= 0.01, "\(across)")
    }

    // MARK: The bench at a bed's foot

    @Test func aBenchAtTheFootBelongsWithTheBed() throws {
        let report = try fixtureReport("bedroom-rect", "bench-at-foot")
        #expect(report.isValid, "\(report.failingHardRules)")
        let bed = try #require(report.findings("bedSideAccess").first)
        #expect(bed.score == 1, "\(bed.message)")
        let past = try #require(bed.measurements.first { $0.key == "footPastBench" })
        #expect(isClose(past.value, 1.18, within: 1e-6))
        #expect(!bed.measurements.contains { $0.key == "footClearance" })
        let context = RuleContext(
            room: try fixtureCatalog.room("bedroom-rect"),
            layout: try fixtureCatalog.layout(room: "bedroom-rect", variant: "bench-at-foot"))
        #expect(!context.accessPoints.contains { $0.itemID == "bench-1" })
    }

    @Test func aBenchOffTheFootIsAnObstacle() throws {
        let report = try fixtureReport("bedroom-rect", "bench-off-the-foot")
        #expect(report.isValid, "\(report.failingHardRules)")
        let bed = try #require(report.findings("bedSideAccess").first)
        #expect(bed.score == 0)
        #expect(!bed.measurements.contains { $0.key == "footPastBench" })
        let context = RuleContext(
            room: try fixtureCatalog.room("bedroom-rect"),
            layout: try fixtureCatalog.layout(room: "bedroom-rect", variant: "bench-off-the-foot"))
        #expect(context.accessPoints.contains { $0.itemID == "bench-1" })
    }

    /// Sliding the bench along the foot until it reaches past the bed's side, away from the foot, and turning it, in
    /// 1 mm and 0.1° steps: `bedSideAccess` fades from the reading past the bench to the reading to it.
    @Test func theFootReadingHasNoStep() throws {
        let rule = BedSideAccessRule()
        let aside = try Self.largestStep(rule, "bedroom-rect", "bench-at-foot", "bench-1", steps: 600) {
            item, step in item.position.z += Double(step) * 0.001
        }
        #expect(aside <= 0.01, "\(aside)")
        let away = try Self.largestStep(rule, "bedroom-rect", "bench-at-foot", "bench-1", steps: 500) {
            item, step in item.position.x += Double(step) * 0.001
        }
        #expect(away <= 0.01, "\(away)")
        let turned = try Self.largestStep(rule, "bedroom-rect", "bench-at-foot", "bench-1", steps: 200) {
            item, step in item.yawDegrees = 90 + Double(step) * 0.1
        }
        #expect(turned <= 0.02, "\(turned)")
    }

    @Test func aBedWithNoBenchIsReadAsBefore() throws {
        let finding = try #require(try fixtureReport("bedroom-rect", "good").findings("bedSideAccess").first)
        #expect(finding.measurements.map(\.key) == ["sideClearance", "sideClearance", "footClearance"])
    }
}
