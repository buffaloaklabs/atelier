import Foundation
import Testing

@testable import AtelierCore

/// A wall lamp related `beside` a chair or a bed that stands against a wall hangs on a wall, within `lampReach` of the
/// seat (decision 931).
struct WallLampBesideTests {
    private typealias S = SolverFixtures

    private func wallLamp() -> ItemIntent {
        S.item("sconce-1", .wallLamp, mount: .wall)
    }

    /// The wall lamp, placed in a layout valid under both the contract's validation and the hard rules, on a wall.
    private func placedLamp(_ intent: DesignIntent, in room: Room) throws -> (PlacedItem, Layout, RuleReport) {
        let validated = try intent.validated(in: room, keptItems: [])
        let output = try S.solve(validated, in: room)
        let best = try #require(output.layouts.first, "\(output.unplaced) \(output.notes)")
        #expect(!best.droppedItemIDs.contains("sconce-1"), "\(output.unplaced) \(output.notes)")
        let lamp = try #require(best.layout.item("sconce-1"))
        _ = try best.layout.validated(in: room)
        let report = RuleCatalog.standard.evaluate(room: room, layout: best.layout)
        #expect(report.isValid)
        #expect(lamp.mount == .wall)
        let nearest = room.walls.map { $0.segment.distance(to: lamp.footprint.backEdge.midpoint) }.min() ?? .infinity
        #expect(nearest <= 0.06, "the lamp's back stands \(nearest) m off the nearest wall")
        return (lamp, best.layout, report)
    }

    @Test func aWallLampHangsBesideAnArmchairAgainstAWall() throws {
        let room = try fixtureCatalog.room("living-rect")
        let intent = S.intent(
            [S.item("armchair-1", .armchair, anchor: true), wallLamp()],
            [
                .againstWall(item: "armchair-1", wallID: nil),
                .beside(item: "sconce-1", target: .item(id: "armchair-1"), side: .either, gapRange: nil),
            ],
            zones: [ZoneIntent(id: "zone", purpose: .reading)])
        let (lamp, layout, report) = try placedLamp(intent, in: room)
        let chair = try #require(layout.item("armchair-1"))
        let distance = lamp.footprint.shape.distance(to: chair.footprint.shape)
        #expect(distance <= RuleConstants.standard.lampReach, "\(distance)")
        let reach = RuleConstants.standard.lampReach
        let finding = try #require(report.findings.first { $0.ruleID == "lightingLayers" })
        #expect(finding.measurements.contains { $0.key == "lampDistance" && $0.value <= reach })
    }

    @Test func aWallLampHangsBesideABedAgainstAWall() throws {
        let room = try fixtureCatalog.room("bedroom-rect")
        let intent = S.intent(
            [S.item("bed-1", .bed, anchor: true), wallLamp()],
            [
                .againstWall(item: "bed-1", wallID: nil),
                .beside(item: "sconce-1", target: .item(id: "bed-1"), side: .either, gapRange: nil),
            ],
            zones: [ZoneIntent(id: "zone", purpose: .sleeping)])
        let (lamp, layout, _) = try placedLamp(intent, in: room)
        let bed = try #require(layout.item("bed-1"))
        let distance = lamp.footprint.shape.distance(to: bed.footprint.shape)
        #expect(distance <= RuleConstants.standard.lampReach, "\(distance)")
    }
}
