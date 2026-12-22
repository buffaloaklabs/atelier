import Foundation
import Testing

@testable import AtelierCore

/// Improve leaves every closet item where it stands, and no move it reports names one (decision 1316).
struct ClosetImproveTests {
    /// `living-rect` with a sliding closet door on wall-3 (x = 4.27, z 0.48 to 1.68) and a walk-in behind it, 1.4 m
    /// deep and 2 m along the wall, 0.12 m past it.
    static func livingRoomWithCloset() throws -> Room {
        var room = try fixtureCatalog.room("living-rect")
        room.openings.append(
            Opening(
                id: "closet-door-1", kind: .closetDoor, wallID: "wall-3", offset: 3.2, width: 1.2, sillHeight: 0,
                height: 2.03, swing: DoorSwing(style: .sliding)))
        room.closets = [
            Closet(
                id: "walk-in-1",
                outline: [Vec2(x: 4.39, z: 0.0), Vec2(x: 5.79, z: 0.0), Vec2(x: 5.79, z: 2.0), Vec2(x: 4.39, z: 2.0)],
                ceilingHeight: 2.44, openingIDs: ["closet-door-1"])
        ]
        return try room.validated()
    }

    @Test func improveLeavesClosetItemsFixed() throws {
        let room = try Self.livingRoomWithCloset()
        let prepared = try PreparedRoom(room)
        // Against the walk-in's far wall, facing the room.
        let closetDresser = ClosetSamples.dresser(at: Vec2(x: 5.555, z: 1.0))
        #expect(ClosetRegions.closetID(of: closetDresser, in: room) == "walk-in-1")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
        layout.items.insert(closetDresser, at: 3)
        layout = try layout.validated(in: room)
        let before = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
        let result = LayoutImprover.improve(
            prepared: prepared, layout: layout, profile: nil, options: LayoutImproverTests.small)
        let improvement = try #require(result)
        #expect(improvement.report.isValid)
        #expect(improvement.report.softScore > before.softScore)
        #expect(improvement.layout.item("dresser-9") == closetDresser)
        #expect(!improvement.moves.isEmpty)
        #expect(!improvement.moves.contains { $0.itemID == "dresser-9" })
        #expect(improvement.layout.items.map(\.id) == layout.items.map(\.id))
        for item in improvement.layout.items where item.id != "dresser-9" {
            #expect(ClosetRegions.closetID(of: item, in: room) == nil, "\(item.id) stands in a closet")
        }
    }

    /// Two overlapping dressers in the walk-in: improve holds them, so its repair is refused rather than moving one,
    /// and there is no improvement.
    @Test func improveNeverMovesAClosetItemToRepairIt() throws {
        let room = try Self.livingRoomWithCloset()
        let prepared = try PreparedRoom(room)
        let first = ClosetSamples.dresser(at: Vec2(x: 5.555, z: 0.6))
        var second = ClosetSamples.dresser(at: Vec2(x: 5.555, z: 1.4))
        second.id = "dresser-10"
        second.name = "dresser-10"
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
        layout.items += [first, second]
        layout = try layout.validated(in: room)
        #expect(!RuleCatalog.standard.evaluate(prepared: prepared, layout: layout).isValid)
        // Repair alone moves one of them inside the walk-in.
        #expect(LayoutRepairer.repair(layout, in: prepared).layout != nil)
        let result = LayoutImprover.improve(
            prepared: prepared, layout: layout, profile: nil, options: LayoutImproverTests.small)
        #expect(result == nil)
    }
}
