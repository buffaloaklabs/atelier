import Foundation
import Testing

@testable import AtelierCore

/// `FocalAxis`: the axis `symmetry` and `focalAxisOffset` read (decision 340).
struct FocalAxisTests {
    /// `living-l-shaped`'s `style-none` sample: the hearth (fireplace-1 at (3.0, 4.75), yaw 180) is the focal point.
    func styleNone() throws -> (room: Room, layout: Layout, axis: FocalAxis) {
        let room = try fixtureCatalog.room("living-l-shaped").validated()
        let layout = try fixtureCatalog.layout(room: "living-l-shaped", variant: "style-none").validated(in: room)
        let focal = try #require(layout.zones.first?.focalPoint)
        return (room, layout, try #require(FocalAxis.of(focal, layout: layout, room: room)))
    }

    @Test func theHearthsAxisRunsIntoTheRoomFromItsFront() throws {
        let (room, layout, axis) = try styleNone()
        let focal = try #require(layout.zones.first?.focalPoint)
        #expect(axis.origin == focalPosition(of: focal, layout: layout, room: room))
        #expect(axis.origin.distance(to: Vec2(x: 3.0, z: 4.5)) < 1e-9)
        #expect(axis.direction.distance(to: Vec2(x: 0, z: -1)) < 1e-9)
        #expect(axis.normal.distance(to: Vec2(x: 1, z: 0)) < 1e-9)
    }

    @Test func lateralAndMirrorMatchTheReadings() throws {
        let (_, layout, axis) = try styleNone()
        let sofa = try #require(layout.item("sofa-1"))
        #expect(abs(axis.lateral(of: sofa.position) - -0.421) < 1e-9)
        let mirrored = axis.mirror(Vec2(x: 1.229, z: 3.309))
        #expect(mirrored.distance(to: Vec2(x: 4.771, z: 3.309)) < 1e-9)
        let pieces = layout.items.filter { $0.zoneID == "conversation" && FocalAxis.isGroupPiece($0) }
        #expect(pieces.map(\.id) == ["sofa-1", "coffee-table-1", "armchair-1", "armchair-2"])
        let readings = TendencyReadings.measure(
            layout, in: try PreparedRoom(try fixtureCatalog.room("living-l-shaped")))
        let offset = try #require(axis.signedOffset(of: pieces))
        #expect(abs(abs(offset) - (readings[.focalAxisOffset] ?? .nan)) < 1e-12)
    }

    @Test func aFocalItemNotPlacedHasNoAxis() throws {
        let (room, layout, _) = try styleNone()
        #expect(FocalAxis.of(.item(id: "tv-1"), layout: layout, room: room) == nil)
        #expect(FocalAxis.of(.feature(id: "no-such-feature"), layout: layout, room: room) == nil)
    }
}
