import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct ItemSelectionTests {
    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private let tolerance = RuleConstants.standard.restingTolerance

    @Test func toggleAddsAndTakesOut() {
        var selection = ItemSelection()
        selection.select(only: "sofa-1")
        #expect(selection.single == "sofa-1")
        selection.toggle("armchair-1")
        #expect(selection.itemIDs == ["sofa-1", "armchair-1"])
        #expect(selection.single == nil)
        selection.toggle("sofa-1")
        #expect(selection.itemIDs == ["armchair-1"])
        #expect(selection.single == "armchair-1")
        selection.toggle("armchair-1")
        #expect(selection.isEmpty)
    }

    @Test func selectingOneReplacesTheRest() {
        var selection = ItemSelection(["sofa-1", "armchair-1", "sofa-1"])
        #expect(selection.itemIDs == ["sofa-1", "armchair-1"])
        selection.select(only: "plant-1")
        #expect(selection.itemIDs == ["plant-1"])
        selection.select(only: nil)
        #expect(selection.isEmpty)
    }

    @Test func keepDropsItemsNotInTheLayout() throws {
        var selection = ItemSelection(["sofa-1", "gone-1", "plant-1"])
        selection.keep(in: try good())
        #expect(selection.itemIDs == ["sofa-1", "plant-1"])
    }

    @Test func aRiderFollowsItsSelectedSupport() throws {
        let layout = try good()
        // table-lamp-1 rests on side-table-1.
        let movers = GroupMove.movers(of: ["table-lamp-1", "side-table-1", "sofa-1"], in: layout, tolerance: tolerance)
        #expect(movers == ["side-table-1", "sofa-1"])
        // Alone, the lamp moves on its own.
        #expect(GroupMove.movers(of: ["table-lamp-1"], in: layout, tolerance: tolerance) == ["table-lamp-1"])
    }

    @Test func lockedItemsAndTheirSupportsStayPut() throws {
        var layout = try good()
        let lamp = try #require(layout.items.firstIndex { $0.id == "table-lamp-1" })
        let armchair = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[lamp].locked = true
        layout.items[armchair].locked = true
        let ids = ["side-table-1", "armchair-1", "sofa-1", "missing-1"]
        #expect(GroupMove.movers(of: ids, in: layout, tolerance: tolerance) == ["sofa-1"])
        #expect(GroupMove.held(of: ids, in: layout, tolerance: tolerance) == ["side-table-1", "armchair-1"])
    }

    @Test func operationsMoveEachByTheOffset() throws {
        let layout = try good()
        let offset = Vec2(x: 0.1, z: -0.2)
        let operations = GroupMove.operations(
            moving: ["sofa-1", "plant-1", "missing-1"], by: offset, in: layout,
            room: try fixtureCatalog.room("living-rect"), tolerance: tolerance)
        #expect(
            operations == [
                .move(itemID: "sofa-1", position: try #require(layout.item("sofa-1")).position + offset),
                .move(itemID: "plant-1", position: try #require(layout.item("plant-1")).position + offset),
            ])
    }

    @Test func aGroupMoveKeepsEveryItemsOffset() throws {
        let layout = try good()
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let offset = Vec2(x: -0.1, z: -0.3)
        let movers = GroupMove.movers(
            of: ["side-table-1", "table-lamp-1", "armchair-1"], in: layout, tolerance: tolerance)
        let result = EditApplier.apply(
            GroupMove.operations(moving: movers, by: offset, in: layout, room: room.room, tolerance: tolerance),
            to: layout, in: room)
        #expect(result.refused.isEmpty)
        let moved = try #require(result.layout)
        for id in ["side-table-1", "table-lamp-1", "armchair-1"] {
            let before = try #require(layout.item(id)).position
            #expect((try #require(moved.item(id)).position - (before + offset)).length < 1e-9)
        }
    }

    @Test func namesAndLists() {
        #expect(GroupMove.stepName("Move", count: 3) == "Move 3 items")
        #expect(GroupMove.list(["a"]) == "a")
        #expect(GroupMove.list(["a", "b"]) == "a and b")
        #expect(GroupMove.list(["a", "b", "c"]) == "a, b and c")
    }
}
