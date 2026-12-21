import Foundation
import Testing

@testable import AtelierCore

/// Repair works inside each closet, as a small room, and never moves an item out of its closet (decision 1316).
struct ClosetRepairTests {
    /// A dresser 0.9 × 0.45 against the closet's far wall (x = 8.12), facing −x, at `z`.
    static func closetDresser(_ id: String, z: Double) -> PlacedItem {
        var dresser = ClosetSamples.dresser(at: Vec2(x: 7.88, z: z))
        dresser.id = id
        dresser.name = id
        return dresser
    }

    @Test func repairNeverMovesAnItemOutOfItsCloset() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)

        // Two closet dressers overlapping along the closet's far wall.
        let first = Self.closetDresser("dresser-9", z: 1.0)
        let second = Self.closetDresser("dresser-10", z: 1.6)
        let overlapping = ClosetSolving.layout(room, [first, second])
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: overlapping).isValid)
        let result = LayoutRepairer.repair(overlapping, in: prepared)
        let repaired = try #require(result.layout, "\(String(describing: result.rejection))")
        #expect(result.report.isValid)
        #expect(RuleCatalog.standard.evaluate(prepared: prepared, layout: repaired).isValid)
        for item in repaired.items {
            #expect(ClosetRegions.closetID(of: item, in: room) == "closet-1", "\(item.id) left the closet")
        }
        #expect(result.itemsMoved >= 1)
        #expect(result.log.map(\.itemID) == ["dresser-9", "dresser-10"])

        // Two benches overlapping in the hall: their repair leaves the closet dresser where it stood.
        let benchA = RepairFixtures.item("bench-1", .bench, width: 1.2, depth: 0.4, x: 3.0, z: 2.7, yaw: 180)
        let benchB = RepairFixtures.item("bench-2", .bench, width: 1.2, depth: 0.4, x: 3.6, z: 2.7, yaw: 180)
        let mixed = ClosetSolving.layout(room, [benchA, first, benchB])
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: mixed).isValid)
        let roomResult = LayoutRepairer.repair(mixed, in: prepared)
        let roomRepaired = try #require(roomResult.layout, "\(String(describing: roomResult.rejection))")
        #expect(roomResult.report.isValid)
        #expect(roomRepaired.item("dresser-9") == first)
        #expect(roomRepaired.items.map(\.id) == ["bench-1", "dresser-9", "bench-2"])
        #expect(roomResult.log.first { $0.itemID == "dresser-9" }?.action == .kept)
        for item in roomRepaired.items {
            #expect(
                ClosetRegions.closetID(of: item, in: room) == ClosetRegions.closetID(of: mixed.item(item.id)!, in: room)
            )
        }
    }

    @Test func repairRejectsWithTheClosetNamed() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        // 2.5 m wide across a closet 2 m across, its center in the closet.
        let huge = PlacedItem(
            id: "dresser-9", kind: .dresser, name: "dresser-9", size: ItemSize(width: 2.5, depth: 0.45, height: 0.8),
            position: Vec2(x: 7.12, z: 1.0), yawDegrees: 0, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer, zoneID: nil, rationale: nil)
        #expect(ClosetRegions.closetID(of: huge, in: room) == "closet-1")
        let result = LayoutRepairer.repair(ClosetSolving.layout(room, [huge]), in: prepared)
        #expect(result.layout == nil)
        let rejection = try #require(result.rejection)
        #expect(rejection.message.hasPrefix("In closet-1: "), "\(rejection.message)")
        #expect(rejection.itemIDs == ["dresser-9"])
        #expect(result.softScoreAfter == nil)
    }

    /// A plant inside a locked bookshelf against the hall's east wall, beside the closet's one door: the only clearing
    /// move within repair's reach is through the wall into the empty closet, and repair refuses it.
    @Test func repairPutsNoRoomItemInAnEmptyCloset() throws {
        var room = ClosetSamples.hallWithCloset()
        room.openings.removeAll { $0.id == "door-7" }
        room.closets = [ClosetSamples.hallCloset(openingIDs: ["door-6"])]
        room = try room.validated()
        let prepared = try PreparedRoom(room)
        let shelf = RepairFixtures.item(
            "bookshelf-1", .bookshelf, width: 1.44, depth: 1.6, x: 5.19, z: 0.73, yaw: 270, locked: true)
        let plant = RepairFixtures.item("plant-1", .plant, width: 0.3, depth: 0.3, x: 5.82, z: 0.73)
        let layout = ClosetSolving.layout(room, [shelf, plant])
        #expect(ClosetRegions.closetID(of: plant, in: room) == nil)
        var unguarded = RepairSession(
            layout: layout, prepared: prepared, options: .standard, budgets: .standard, probe: nil)
        let through = unguarded.run()
        let moved = try #require(through.layout?.item("plant-1"), "\(String(describing: through.rejection))")
        #expect(ClosetRegions.closetID(of: moved, in: room) == "closet-1")

        let result = LayoutRepairer.repair(layout, in: prepared)
        #expect(result.layout == nil)
        #expect(result.rejection?.itemIDs.contains("plant-1") == true)
    }

    /// The parts share the caller's evaluation cap.
    @Test func closetRepairStaysWithinTheEvaluationCap() throws {
        let room = ClosetSamples.hallWithCloset()
        let prepared = try PreparedRoom(room)
        let layout = ClosetSolving.layout(
            room, [Self.closetDresser("dresser-9", z: 1.0), Self.closetDresser("dresser-10", z: 1.6)])
        for cap in [4, 8, 12] {
            let (result, evaluations) = LayoutRepairer.repairCounting(layout, in: prepared, evaluationCap: cap)
            #expect(evaluations <= cap, "cap \(cap)")
            #expect(result.layout != nil || result.rejection?.reason == .evaluationBudget, "cap \(cap)")
        }
        #expect(LayoutRepairer.repairCounting(layout, in: prepared, evaluationCap: 4).result.layout == nil)
    }
}
