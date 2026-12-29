import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct ItemHitTestTests {
    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    @Test func aSurfaceItemIsAboveItsSupport() throws {
        let layout = try good()
        let tv = try #require(layout.item("tv-1"))
        #expect(ItemHitTest.item(at: tv.position, in: layout) == "tv-1")
    }

    @Test func aClickInAClosetSelectsItsItem() throws {
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        #expect(ItemHitTest.item(at: Vec2(x: 1.375, z: -1.35), in: layout) == "dresser-2")
    }

    @Test func aFloorItemIsHit() throws {
        let layout = try good()
        let sofa = try #require(layout.item("sofa-1"))
        #expect(ItemHitTest.item(at: sofa.position, in: layout) == "sofa-1")
    }

    @Test func aRugIsHitWhereNothingElseStands() throws {
        let layout = try good()
        let rug = try #require(layout.item("rug-1"))
        let others = layout.items.filter { $0.id != "rug-1" }.map(\.footprint.shape)
        let box = rug.footprint
        var found: Vec2?
        var x = box.center.x - box.width / 2
        search: while x <= box.center.x + box.width / 2 {
            var z = box.center.z - box.depth / 2
            while z <= box.center.z + box.depth / 2 {
                let point = Vec2(x: x, z: z)
                if box.shape.contains(point) && !others.contains(where: { $0.contains(point) }) {
                    found = point
                    break search
                }
                z += 0.05
            }
            x += 0.05
        }
        let point = try #require(found)
        #expect(ItemHitTest.item(at: point, in: layout) == "rug-1")
    }

    @Test func nothingIsHitOutsideTheRoom() throws {
        #expect(ItemHitTest.item(at: Vec2(x: -3, z: -3), in: try good()) == nil)
    }

    // MARK: Wall-mounted items (decision 2005)

    /// `good` with a picture on the wall behind the sofa, whose bar is drawn in front of its footprint, over the sofa's back.
    private func goodWithArt() throws -> (layout: Layout, art: PlacedItem, room: PreparedRoom) {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var layout = try good()
        let art = try ItemFactory.mountedItem(kind: .wallArt, at: Vec2(x: 1.8, z: 4.8), in: layout, room: room).get()
        layout.items.append(art)
        return (layout, art, room)
    }

    private func drawn(_ item: PlacedItem) -> OrientedBox {
        PlanScene.drawnBox(of: item, pixelsPerMeter: PlanOptions.canvas.pixelsPerMeter)
    }

    /// A point on the art's bar, `depth` of the way into the room from the bar's back.
    private func point(onTheBarOf item: PlacedItem, depth: Double) -> Vec2 {
        let bar = drawn(item)
        return bar.center + bar.forward * (bar.depth * (depth - 0.5))
    }

    @Test(arguments: [0.05, 0.5, 0.95])
    func aClickOnAWallItemsBarSelectsIt(depth: Double) throws {
        let (layout, art, _) = try goodWithArt()
        #expect(ItemHitTest.item(at: point(onTheBarOf: art, depth: depth), in: layout) == art.id)
        // Its footprint, under the wall's stroke, still finds it.
        #expect(ItemHitTest.item(at: art.position, in: layout) == art.id)
    }

    @Test func aClickInFrontOfTheBarSelectsWhatStandsThere() throws {
        let (layout, art, _) = try goodWithArt()
        #expect(ItemHitTest.item(at: point(onTheBarOf: art, depth: 1.2), in: layout) == "sofa-1")
    }

    @Test func aRectangleOverAWallItemsBarSelectsIt() throws {
        let (layout, art, _) = try goodWithArt()
        let bar = point(onTheBarOf: art, depth: 0.7)
        let touching = SelectionRectangle(
            start: bar, end: bar + art.footprint.forward * 0.5, before: ItemSelection([]), isExtending: false)
        #expect(touching.items(in: layout).contains(art.id))
        let short = point(onTheBarOf: art, depth: 1.2)
        let clear = SelectionRectangle(
            start: short, end: short + art.footprint.forward * 0.5, before: ItemSelection([]), isExtending: false)
        #expect(!clear.items(in: layout).contains(art.id))
    }

    @Test func aPieceDroppedOnAWallItemsBarGoesOnThatItem() throws {
        let (layout, art, room) = try goodWithArt()
        let print = Piece(
            id: "made-up-print", name: "Made-up Print", kind: .wallArt,
            size: ItemSize(width: 0.6, depth: 0.04, height: 0.4), status: .considering)
        let drop = try PiecePlacing.drop(print, at: point(onTheBarOf: art, depth: 0.7), in: layout, room: room).get()
        guard case .setPiece(let itemID) = drop else {
            Issue.record("expected the piece on the art, got \(drop)")
            return
        }
        #expect(itemID == art.id)
    }

    /// Only a wall-mounted item is drawn off its footprint.
    @Test func otherItemsAreFoundByTheirFootprints() throws {
        for item in try good().items where item.mount != .wall {
            #expect(PlanScene.hitBox(of: item, pixelsPerMeter: 65) == item.footprint)
        }
    }
}
