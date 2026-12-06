import Foundation
import Testing

@testable import AtelierCore

/// `FocalAxis`: the axis `symmetry` and `focalAxisOffset` read, shared with the search (decision 340).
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

    @Test func aMirroredYawFacesTheAxisFromTheOtherSide() {
        // The hearth's axis runs along −z: a chair facing +x mirrors to one facing −x, and one facing along the axis
        // keeps its yaw.
        let alongMinusZ = FocalAxis(origin: Vec2(x: 3, z: 4.5), direction: Vec2(x: 0, z: -1))
        #expect(abs(alongMinusZ.mirror(yawDegrees: 90) - 270) < 1e-9)
        #expect(abs(alongMinusZ.mirror(yawDegrees: 270) - 90) < 1e-9)
        #expect(abs(alongMinusZ.mirror(yawDegrees: 0)) < 1e-9)
        #expect(abs(alongMinusZ.mirror(yawDegrees: 180) - 180) < 1e-9)
        // A fireplace on a wall at x = 0 facing +x: its axis runs along +x.
        let alongPlusX = FocalAxis(origin: Vec2(x: 0.25, z: 2), direction: Vec2(x: 1, z: 0))
        #expect(abs(alongPlusX.mirror(yawDegrees: 0) - 180) < 1e-9)
        #expect(abs(alongPlusX.mirror(yawDegrees: 90) - 90) < 1e-9)
        #expect(abs(alongPlusX.mirror(yawDegrees: 45) - 135) < 1e-9)
        // A mirrored point and a mirrored yaw agree: a chair beside the axis, facing it, faces it after the mirror.
        let point = alongPlusX.mirror(Vec2(x: 2, z: 1))
        #expect(point.distance(to: Vec2(x: 2, z: 3)) < 1e-9)
    }

    @Test func theBalancingLateralZerosTheGroupsOffset() throws {
        let (_, layout, axis) = try styleNone()
        let sofa = try #require(layout.item("sofa-1"))
        let lateral = try #require(axis.balancingLateral(of: [sofa], addingArea: 0.45))
        #expect(abs(lateral - 1.53 * 0.421 / 0.45) < 1e-9)
        #expect(axis.balancingLateral(of: [sofa], addingArea: 0) == nil)
        // The table at that lateral, its center on the sofa's line across, zeros the pair's offset.
        var table = try #require(layout.item("coffee-table-1"))
        table.size = ItemSize(width: 0.9, depth: 0.5, height: 0.4)
        table.position = axis.origin + axis.normal * lateral + axis.direction * 1
        #expect(abs(try #require(axis.signedOffset(of: [sofa, table]))) < 1e-9)
    }

    @Test func aFocalItemNotPlacedHasNoAxis() throws {
        let (room, layout, _) = try styleNone()
        #expect(FocalAxis.of(.item(id: "tv-1"), layout: layout, room: room) == nil)
        #expect(FocalAxis.of(.feature(id: "no-such-feature"), layout: layout, room: room) == nil)
    }

    @Test func aProfileSeeksAnAxisByItsTargets() throws {
        func profile(_ tendencies: [Tendency]) -> DesignProfile { ProfileTestSupport.profile(tendencies: tendencies) }
        #expect(profile([Tendency(measure: .focalAxisOffset, minimum: nil, maximum: 0.15)]).seeksAxis)
        #expect(profile([Tendency(measure: .symmetry, minimum: 0.75, maximum: nil)]).seeksAxis)
        #expect(!profile([Tendency(measure: .symmetry, minimum: nil, maximum: 0.6)]).seeksAxis)
        #expect(!profile([Tendency(measure: .plants, minimum: 1, maximum: nil)]).seeksAxis)
        #expect(!profile([]).seeksAxis)
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        let seeking = playbook.profiles.filter(\.seeksAxis).map(\.id)
        #expect(seeking == ["classical-symmetry"])
        #expect(playbook.profiles.count == 4)
    }
}
