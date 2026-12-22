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
}
