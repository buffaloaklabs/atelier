import Foundation
import Testing

@testable import AtelierCore

/// `doorClearDepth`: open floor straight into the room in front of every door, closet door and passage.
struct DoorClearDepthRuleTests {
    static let rule = DoorClearDepthRule()

    static func finding(_ report: RuleReport, _ opening: String) throws -> RuleFinding {
        try #require(report.findings("doorClearDepth").first { $0.openingIDs == [opening] })
    }

    static func depth(_ finding: RuleFinding) throws -> Double {
        try #require(finding.measurements.first { $0.key == "clearDepth" }).value
    }

    /// `living-rect/plant-ahead-of-door` with the plant changed by `change`, or the items reordered by `reorder`.
    static func plant(
        _ change: (inout PlacedItem) -> Void, reorder: ([PlacedItem]) -> [PlacedItem] = { $0 }
    ) throws -> RuleReport {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "plant-ahead-of-door")
        let index = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        change(&layout.items[index])
        layout.items = reorder(layout.items)
        return RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
    }

    @Test func aPlantAheadOfTheDoorScoresLow() throws {
        let report = try fixtureReport("living-rect", "plant-ahead-of-door")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, "door-1")
        #expect(finding.itemIDs == ["plant-1"])
        #expect(isClose(try Self.depth(finding), 0.88, within: 1e-4))
        #expect(isClose(try #require(finding.score), (0.88 - 0.76) / (1.22 - 0.76), within: 1e-3))
        #expect(finding.measurements[0].name == "clear depth in front of door-1")
        #expect(
            finding.message
                == "In front of door-1: 2′ 10½″ (ideal at least 4′ 0″) clear into the room to Fiddle-leaf fig.")
        #expect(finding.overlays.count == 1)
    }

    @Test func theGoodLivingRoomIsOpenAheadOfItsDoor() throws {
        let finding = try Self.finding(try fixtureReport("living-rect", "good"), "door-1")
        #expect(finding.itemIDs == ["armchair-1"])
        #expect(isClose(try Self.depth(finding), 3.0, within: 1e-4))
        #expect(finding.score == 1 && finding.overlays.isEmpty)
    }

    /// The bounds: 1.22 m scores 1, halfway to 0.76 m scores 0.5, and 0.77 m, just past the approach, close to 0. The
    /// plant stands toward the opening's far end from the hinge, clear of the door's swing.
    @Test(arguments: [(1.22, 1.0), (0.99, 0.5), (0.77, 0.0217)])
    func theDepthIsScoredBetweenItsBounds(depth: Double, score: Double) throws {
        let report = try Self.plant { $0.position = Vec2(x: 3.25, z: depth + 0.175) }
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, "door-1")
        #expect(isClose(try Self.depth(finding), depth, within: 1e-4))
        #expect(isClose(try #require(finding.score), score, within: 1e-3))
    }

    @Test func aRugOrAnItemBesideTheOpeningIsNotCounted() throws {
        let rug = try Self.finding(try Self.plant { $0.kind = .rug }, "door-1")
        #expect(isClose(try Self.depth(rug), 3.0, within: 1e-4) && rug.itemIDs == ["armchair-1"])
        // Moved past the opening's start (x 3.06): beside it, not ahead of it.
        let beside = try Self.finding(try Self.plant { $0.position.x = 3.06 - 0.18 }, "door-1")
        #expect(isClose(try Self.depth(beside), 3.0, within: 1e-4))
    }

    /// Fix round 1: an item the sweep passes over, reaching into the strip by less than its end inset, is not named
    /// when the wall beyond ends the sweep.
    @Test func anItemPassedOverIsNotNamed() throws {
        // A plant 1.0 m from the wall reaching 5 cm past the opening's start (x 3.06), under the 9 cm inset.
        let finding = try Self.finding(
            try Self.plant { $0.position = Vec2(x: 3.06 + 0.05 - 0.175, z: 1.175) }, "door-1")
        #expect(isClose(try Self.depth(finding), 3.0, within: 1e-4))
        #expect(finding.itemIDs == ["armchair-1"], "\(finding.message)")
        // In a layout with only that plant, the wall ends the sweep and nothing is named.
        let room = try fixtureCatalog.room("living-rect")
        let plant = makeItem(
            id: "plant-1", kind: .plant, size: ItemSize(width: 0.35, depth: 0.35, height: 1.0),
            position: Vec2(x: 3.06 + 0.05 - 0.175, z: 1.175))
        let alone = try #require(
            Self.rule.evaluate(RuleContext(room: room, layout: makeLayout(items: [plant], roomID: room.id))).first)
        #expect(alone.itemIDs.isEmpty && alone.message.hasSuffix("clear into the room."), "\(alone.message)")
    }

    @Test func theFindingDoesNotDependOnItemOrder() throws {
        let forward = try Self.finding(try Self.plant { _ in }, "door-1")
        let reversed = try Self.finding(try Self.plant({ _ in }, reorder: { $0.reversed() }), "door-1")
        #expect(forward == reversed)
    }

    @Test func closetDoorsAndPassagesAreJudged() throws {
        let closet = try Self.finding(try fixtureReport("bedroom-rect", "good"), "closet-1")
        #expect(closet.itemIDs == ["bed-1"])
        let passage = try Self.finding(try fixtureReport("living-narrow", "good"), "passage-1")
        #expect(isClose(try Self.depth(passage), 2.3, within: 1e-3))
    }

    @Test func aLayoutWithNoFloorItemIsNotJudged() throws {
        let room = try fixtureCatalog.room("living-rect")
        let light = makeItem(
            id: "ceiling-light-1", kind: .ceilingLight, size: ItemSize(width: 0.5, depth: 0.5, height: 0.15),
            position: Vec2(x: 2.1, z: 2.4), elevation: 2.29, mount: .surface)
        let findings = Self.rule.evaluate(RuleContext(room: room, layout: makeLayout(items: [light], roomID: room.id)))
        #expect(findings.map(\.status) == [.notApplicable])
    }

    @Test func noOverlaysAreBuiltWithoutDetail() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "plant-ahead-of-door")
        let context = RuleContext(prepared: prepared, layout: layout, buildsDetail: false)
        #expect(Self.rule.evaluate(context).allSatisfy { $0.overlays.isEmpty })
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.doorClearDepthIdeal == 1.22...Double.infinity)
        #expect(c.doorClearDepthAcceptable == c.doorApproachDepth...Double.infinity)
        let thresholds = Self.rule.thresholds(c)
        #expect(thresholds.map(\.key) == ["clearDepth"])
        #expect(thresholds[0].ideal == c.doorClearDepthIdeal && thresholds[0].acceptable == c.doorClearDepthAcceptable)
        #expect(Set(Self.rule.constantsRead).isSuperset(of: ["doorClearDepthIdeal", "doorClearDepthAcceptable"]))
        #expect(Self.rule.severity == .soft(weight: 1))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "doorClearDepth") == ids.firstIndex(of: "doorwayUncrowded").map { $0 + 1 })
    }
}
