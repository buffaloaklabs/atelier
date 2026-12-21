import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `PoseOperations`: the moves and turns that take items from one layout's poses to another's (decision 1206), in
/// `living-rect/good`, where `table-lamp-1` rests on `side-table-1`.
struct PoseOperationsTests {
    private func room() throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room("living-rect"))
    }

    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func changing(_ layout: Layout, _ id: String, _ change: (inout PlacedItem) -> Void) throws -> Layout {
        var layout = layout
        let index = try #require(layout.items.firstIndex { $0.id == id })
        change(&layout.items[index])
        return layout
    }

    private func applied(_ operations: [EditOperation], to layout: Layout, in room: PreparedRoom) throws -> Layout {
        let result = EditApplier.apply(operations, to: layout, in: room)
        #expect(result.refused.isEmpty, "\(result.refused)")
        return try #require(result.layout)
    }

    @Test func supportsMoveBeforeTheirRiders() throws {
        let room = try room()
        let before = try good()
        var after = try changing(before, "side-table-1") { $0.position = Vec2(x: 3.0, z: 4.58) }
        after = try changing(after, "table-lamp-1") { $0.position = Vec2(x: 3.05, z: 4.58) }
        // Riders listed first: the operations still move the table first, which carries the lamp, then the lamp.
        let operations = PoseOperations.operations(
            from: before, to: after, itemIDs: ["table-lamp-1", "side-table-1"], room: room)
        #expect(
            operations == [
                .move(itemID: "side-table-1", position: Vec2(x: 3.0, z: 4.58)),
                .move(itemID: "table-lamp-1", position: Vec2(x: 3.05, z: 4.58)),
            ])
        let result = try applied(operations, to: before, in: room)
        #expect(PoseOperations.matches(result, after, itemIDs: ["side-table-1", "table-lamp-1"]))

        // A lamp carried to where it should stand needs no move of its own.
        let carried = try changing(after, "table-lamp-1") { $0.position = Vec2(x: 3.0, z: 4.58) }
        let carriedOperations = PoseOperations.operations(
            from: before, to: carried, itemIDs: ["table-lamp-1", "side-table-1"], room: room)
        #expect(carriedOperations == [.move(itemID: "side-table-1", position: Vec2(x: 3.0, z: 4.58))])
        #expect(
            PoseOperations.matches(
                try applied(carriedOperations, to: before, in: room), carried,
                itemIDs: ["side-table-1", "table-lamp-1"]))
    }

    @Test func anElevationChangeIsRemoveThenPlace() throws {
        let room = try room()
        let before = try good()
        let after = try changing(before, "ceiling-light-1") { $0.elevation = 2.0 }
        let target = try #require(after.item("ceiling-light-1"))
        let operations = PoseOperations.operations(from: before, to: after, itemIDs: ["ceiling-light-1"], room: room)
        #expect(operations == [.remove(itemID: "ceiling-light-1"), .place(item: target)])
        #expect(
            PoseOperations.matches(try applied(operations, to: before, in: room), after, itemIDs: ["ceiling-light-1"]))
    }

    @Test func unchangedFieldsMakeNoOperation() throws {
        let room = try room()
        let before = try good()
        #expect(
            PoseOperations.operations(from: before, to: before, itemIDs: ["sofa-1", "armchair-1"], room: room).isEmpty)

        let turned = try changing(before, "armchair-1") { $0.yawDegrees = 0 }
        let operations = PoseOperations.operations(
            from: before, to: turned, itemIDs: ["sofa-1", "armchair-1"], room: room)
        #expect(operations == [.rotate(itemID: "armchair-1", yawDegrees: 0)])

        let moved = try changing(before, "armchair-1") { $0.position = Vec2(x: 3.2, z: 3.425) }
        #expect(
            PoseOperations.operations(from: before, to: moved, itemIDs: ["armchair-1"], room: room)
                == [.move(itemID: "armchair-1", position: Vec2(x: 3.2, z: 3.425))])

        // Matching holds within 1 mm and 0.1°, and fails past them.
        let nudged = try changing(before, "armchair-1") {
            $0.position = Vec2(x: 3.3255, z: 3.425)
            $0.yawDegrees = 270.05
        }
        #expect(PoseOperations.matches(before, nudged, itemIDs: ["armchair-1"]))
        #expect(!PoseOperations.matches(before, moved, itemIDs: ["armchair-1"]))
        #expect(!PoseOperations.matches(before, turned, itemIDs: ["armchair-1"]))
    }

    @Test func aRemovedSupportsOtherRidersArePlacedAgain() throws {
        let room = try room()
        let before = try good()
        // tv-1 rests on tv-stand-1; only the stand is asked about, and its elevation changes.
        let after = try changing(before, "tv-stand-1") { $0.elevation = 0.05 }
        let stand = try #require(after.item("tv-stand-1"))
        let tv = try #require(after.item("tv-1"))
        let operations = PoseOperations.operations(from: before, to: after, itemIDs: ["tv-stand-1"], room: room)
        #expect(operations == [.remove(itemID: "tv-stand-1"), .place(item: stand), .place(item: tv)])
        let result = try applied(operations, to: before, in: room)
        #expect(PoseOperations.matches(result, after, itemIDs: ["tv-stand-1", "tv-1"]))
    }

    @Test func aStacksRidersArePlacedAgainSupportsFirst() throws {
        let room = try room()
        var before = try good()
        // A three-high stack, listed out of order: a made-up box on table-lamp-1 on side-table-1.
        let box = PlacedItem(
            id: "other-1", kind: .other, name: "Made-up box", size: ItemSize(width: 0.1, depth: 0.1, height: 0.1),
            position: Vec2(x: 3.2, z: 4.58), yawDegrees: 180, elevation: 1.15, mount: .surface, placedBy: .user)
        let lampIndex = try #require(before.items.firstIndex { $0.id == "table-lamp-1" })
        before.items.insert(box, at: lampIndex)
        let after = try changing(before, "side-table-1") { $0.elevation = 0.02 }
        let table = try #require(after.item("side-table-1"))
        let lamp = try #require(after.item("table-lamp-1"))
        // The lamp, a carried support, is asked about too; the box is not.
        let operations = PoseOperations.operations(
            from: before, to: after, itemIDs: ["side-table-1", "table-lamp-1"], room: room)
        #expect(
            operations == [.remove(itemID: "side-table-1"), .place(item: table), .place(item: lamp), .place(item: box)])
        let result = try applied(operations, to: before, in: room)
        #expect(PoseOperations.matches(result, after, itemIDs: ["side-table-1", "table-lamp-1", "other-1"]))
    }

    /// Under a profile that allows angled furniture the table turns to 195°, carrying its lamp round, so a lamp that
    /// stays where it stood needs a move back.
    @Test func aTurnOnlyTheProfileAllowsIsFollowed() throws {
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let angled = playbook.profiles.first { $0.allowsAngledFurniture }
        let profile = try #require(angled)
        let room = try room()
        let before = try changing(try good(), "table-lamp-1") { $0.position = Vec2(x: 3.3, z: 4.58) }
        let after = try changing(before, "side-table-1") { $0.yawDegrees = 195 }
        let operations = PoseOperations.operations(
            from: before, to: after, itemIDs: ["side-table-1", "table-lamp-1"], room: room, profile: profile)
        #expect(operations.count == 2)
        let result = EditApplier.apply(operations, to: before, in: room, profile: profile)
        #expect(result.refused.isEmpty)
        #expect(
            PoseOperations.matches(
                try #require(result.layout), after, itemIDs: ["side-table-1", "table-lamp-1"]))
    }
}
