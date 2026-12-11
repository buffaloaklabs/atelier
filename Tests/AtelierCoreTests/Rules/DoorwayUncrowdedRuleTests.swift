import Foundation
import Testing

@testable import AtelierCore

/// `doorwayUncrowded`: nothing stands hard beside a door, closet door or passage along its wall.
struct DoorwayUncrowdedRuleTests {
    static let rule = DoorwayUncrowdedRule()

    static func finding(_ report: RuleReport, _ opening: String) throws -> RuleFinding {
        try #require(report.findings("doorwayUncrowded").first { $0.openingIDs == [opening] })
    }

    static func gaps(_ finding: RuleFinding) -> [Double] {
        finding.measurements.map(\.value)
    }

    /// `living-rect/plant-beside-door` with the plant changed by `change`.
    static func plant(_ change: (inout PlacedItem) -> Void) throws -> RuleReport {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "plant-beside-door")
        let index = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        change(&layout.items[index])
        return RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
    }

    @Test func aPlantBesideTheDoorFails() throws {
        let report = try fixtureReport("living-rect", "plant-beside-door")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, "door-1")
        #expect(finding.itemIDs == ["plant-1"])
        #expect(isClose(Self.gaps(finding)[0], 0.005, within: 1e-4))
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.measurements[0].name == "clear along wall-4 from door-1 to plant-1")
        #expect(finding.message == "Beside door-1: Fiddle-leaf fig stands 0′ 0″ (ideal at least 1′ 6″) along the wall.")
        #expect(finding.overlays.count == 1)
    }

    /// In the good living room the TV stand ends 0.41 m from the door's edge.
    @Test func theGoodLivingRoomsTVStandIsCloseToTheDoor() throws {
        let finding = try Self.finding(try fixtureReport("living-rect", "good"), "door-1")
        #expect(finding.itemIDs == ["tv-stand-1"])
        #expect(isClose(Self.gaps(finding)[0], 0.41, within: 1e-4))
        #expect(isClose(try #require(finding.score), (0.41 - 0.15) / (0.46 - 0.15), within: 1e-3))
    }

    @Test func nothingBesideAnyOpeningIsNotApplicable() throws {
        let findings = try fixtureReport("office-small", "good").findings("doorwayUncrowded")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
        #expect(findings[0].message == "Nothing stands beside a door, closet door or passage.")
    }

    @Test func aRugOrAnItemBeyondTheApproachDepthIsNotCounted() throws {
        let rug = try Self.plant { $0.kind = .rug }
        #expect(try Self.finding(rug, "door-1").itemIDs == ["tv-stand-1"])
        // 0.79 m out from the wall, past `doorApproachDepth`.
        let out = try Self.plant { $0.position.z = 0.79 + 0.175 }
        #expect(try Self.finding(out, "door-1").itemIDs == ["tv-stand-1"])
        // 0.74 m out, it still stands within the band.
        let within = try Self.plant { $0.position.z = 0.74 + 0.175 }
        #expect(try Self.finding(within, "door-1").itemIDs == ["plant-1"])
    }

    @Test func bothSidesAreMeasured() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.append(
            makeItem(
                id: "plant-2", kind: .plant, size: ItemSize(width: 0.2, depth: 0.2, height: 0.8),
                position: Vec2(x: 4.15, z: 0.12)))
        let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, "door-1")
        // The side toward the wall's start first: wall-4 runs from (4.27, 0) toward the origin.
        #expect(finding.itemIDs == ["plant-2", "tv-stand-1"])
        #expect(
            isClose(Self.gaps(finding)[0], 0.08, within: 1e-4) && isClose(Self.gaps(finding)[1], 0.41, within: 1e-4))
        #expect(finding.score == 0)
    }

    @Test func closetDoorsAndPassagesAreJudged() throws {
        // `bedroom-rect/good`'s dresser moved to the door's wall in Task 6b; its variants keep it by the closet.
        let closet = try Self.finding(try fixtureReport("bedroom-rect", "nightstand-adrift"), "closet-1")
        #expect(closet.itemIDs == ["dresser-1"])
        let passage = try Self.finding(try fixtureReport("living-narrow", "good"), "passage-1")
        #expect(passage.measurements.count == 2)
    }

    /// Fix round 1, A3: two items at the same distance along the wall are told apart by ID, not by layout order.
    @Test func aTieGoesToTheLowerItemID() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "plant-beside-door")
        var twin = try #require(layout.items.first { $0.id == "plant-1" })
        twin.id = "a-plant"
        twin.position.z = 0.55
        layout.items.append(twin)
        let report = RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
        #expect(try Self.finding(report, "door-1").itemIDs == ["a-plant"])
    }

    /// Fix round 1, A4: the three new rules that draw build no overlays when findings carry no detail.
    @Test func noOverlaysAreBuiltWithoutDetail() throws {
        for (room, variant) in [
            ("living-rect", "plant-beside-door"), ("living-rect", "side-table-facing-wall"),
            ("office-small", "desk-chair-turned-away"),
        ] {
            let prepared = try PreparedRoom(fixtureCatalog.room(room))
            let layout = try fixtureCatalog.layout(room: room, variant: variant)
            let context = RuleContext(prepared: prepared, layout: layout, buildsDetail: false)
            for rule in [DoorwayUncrowdedRule() as any DesignRule, FrontIsOpenRule(), DeskChairAtDeskRule()] {
                #expect(rule.evaluate(context).allSatisfy { $0.overlays.isEmpty }, "\(variant) \(rule.id)")
            }
        }
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.doorwayClearIdeal == 0.46...Double.infinity && c.doorwayClearAcceptable == 0.15...Double.infinity)
        let thresholds = Self.rule.thresholds(c)
        #expect(thresholds.map(\.key) == ["clearBeside"])
        #expect(thresholds[0].ideal == c.doorwayClearIdeal && thresholds[0].acceptable == c.doorwayClearAcceptable)
        #expect(
            Set(Self.rule.constantsRead) == [
                "doorwayClearIdeal", "doorwayClearAcceptable", "doorApproachDepth", "walkableSillMaximum",
            ])
        #expect(Self.rule.severity == .soft(weight: 1))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "doorwayUncrowded") == ids.firstIndex(of: "sofaBackToEntry").map { $0 + 1 })
    }
}
