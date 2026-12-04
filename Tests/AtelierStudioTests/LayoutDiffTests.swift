import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct LayoutDiffTests {
    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func edit(_ layout: Layout, _ id: String, _ change: (inout PlacedItem) -> Void) -> Layout {
        var layout = layout
        let index = layout.items.firstIndex { $0.id == id }!
        change(&layout.items[index])
        return layout
    }

    @Test func equalLayoutsGiveNothing() throws {
        let layout = try good()
        #expect(LayoutDiff.operations(from: layout, to: layout).isEmpty)
    }

    @Test func zonesStyleAndProvenanceAreNotCompared() throws {
        let before = try good()
        var after = before
        after.zones.removeAll()
        after.provenance = LayoutProvenance(path: .edited, createdAt: Date(timeIntervalSince1970: 0))
        #expect(LayoutDiff.operations(from: before, to: after).isEmpty)
    }

    /// The profile is the one part of provenance compared: a style change is recorded as `setProfile`, after the
    /// item changes (decision 285).
    @Test func aChangedProfileIsASetProfileAfterTheItems() throws {
        let before = try good()
        var after = edit(before, "plant-1") { $0.position = Vec2(x: 1.2, z: 1) }
        after.provenance.profileID = "japandi"
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .move(itemID: "plant-1", position: Vec2(x: 1.2, z: 1)), .setProfile(profileID: "japandi"),
            ])
        #expect(LayoutDiff.operations(from: after, to: before).last == .setProfile(profileID: nil))
    }

    /// In the order of `after`'s items: `sofa-1` comes before `armchair-1` in the fixture.
    @Test func aMoveAndALock() throws {
        let before = try good()
        let position = Vec2(x: 3.0, z: 2.6)
        var after = edit(before, "armchair-1") { $0.position = position }
        after = edit(after, "sofa-1") { $0.locked = true }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .lock(itemID: "sofa-1"), .move(itemID: "armchair-1", position: position),
            ])
        #expect(LayoutDiff.operations(from: after, to: before).contains(.unlock(itemID: "sofa-1")))
    }

    @Test func aRemoval() throws {
        let before = try good()
        var after = before
        after.items.removeAll { $0.id == "plant-1" }
        #expect(LayoutDiff.operations(from: before, to: after) == [.remove(itemID: "plant-1")])
    }

    @Test func aNewItemIsPlaced() throws {
        let before = try good()
        var item = before.item("plant-1")!
        item.id = "plant-2"
        item.position = Vec2(x: 3.9, z: 0.4)
        var after = before
        after.items.append(item)
        #expect(LayoutDiff.operations(from: before, to: after) == [.place(item: item)])
    }

    @Test func anyOtherChangeRemovesAndPlacesAgain() throws {
        let before = try good()
        let after = edit(before, "table-lamp-1") { $0.elevation = 0.7 }
        let lamp = after.item("table-lamp-1")!
        #expect(
            LayoutDiff.operations(from: before, to: after) == [.remove(itemID: "table-lamp-1"), .place(item: lamp)])
    }

    @Test func aResizeComesBeforeATurn() throws {
        let before = try good()
        let size = ItemSize(width: 2.0, depth: 0.9, height: 0.8)
        let after = edit(before, "sofa-1") {
            $0.size = size
            $0.yawDegrees = 90
        }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .resize(itemID: "sofa-1", size: size), .rotate(itemID: "sofa-1", yawDegrees: 90),
            ])
    }

    @Test func removalsComeFirstThenItemsInTheirNewOrder() throws {
        let before = try good()
        var after = edit(before, "table-lamp-1") { $0.name = "Brass lamp" }
        after = edit(after, "armchair-1") { $0.position = Vec2(x: 3.0, z: 2.6) }
        after.items.removeAll { $0.id == "plant-1" }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .remove(itemID: "table-lamp-1"), .remove(itemID: "plant-1"),
                .move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)),
                .place(item: after.item("table-lamp-1")!),
            ])
    }
}
