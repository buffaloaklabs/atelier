import Foundation
import Testing

@testable import AtelierCore

/// The yaws an item may take under a profile (`ProfileYaws`).
struct ProfileYawsTests {
    static let angled = ProfileTestSupport.profile(allowsAngledFurniture: true)

    static func livingRect() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    static func media(_ layout: Layout) throws -> Zone {
        try #require(layout.zones.first { $0.id == "media" })
    }

    @Test func noProfileGivesTheRoomsYaws() throws {
        let (room, layout) = try Self.livingRect()
        let chair = try #require(layout.item("armchair-1"))
        let zone = try Self.media(layout)
        #expect(
            ProfileYaws.yaws(for: chair, zone: zone, in: room, layout: layout, profile: nil) == room.directions.yaws)
        let plain = ProfileTestSupport.profile(allowsAngledFurniture: false)
        #expect(
            ProfileYaws.yaws(for: chair, zone: zone, in: room, layout: layout, profile: plain) == room.directions.yaws)
    }

    @Test func anAngledProfileAddsFifteenDegreeSteps() throws {
        let (room, layout) = try Self.livingRect()
        let chair = makeItem(id: "armchair-9", kind: .armchair, position: Vec2(x: 2, z: 2))
        let yaws = ProfileYaws.yaws(for: chair, zone: nil, in: room, layout: layout, profile: Self.angled)
        #expect(yaws.count == 24, "\(yaws)")
        for (index, yaw) in yaws.enumerated() {
            #expect(isClose(yaw, Double(index) * 15, within: 1e-9), "\(yaws)")
        }
        #expect(room.directions.yaws.allSatisfy(yaws.contains))
    }

    /// `armchair-1` at (3.325, 3.425) in `living-rect/good`, off the axis of `tv-1` at (1.775, 0.25): its bearing to the
    /// TV is atan2(−1.55, −3.175), a yaw of about 206.0°, which is added. A dining chair there, a seat that faces its
    /// table rather than a focal point, gets the steps and no focal yaw.
    @Test func theFocalYawIsAdded() throws {
        let (room, layout) = try Self.livingRect()
        let chair = try #require(layout.item("armchair-1"))
        let tv = try #require(layout.item("tv-1"))
        let zone = try Self.media(layout)
        let yaws = ProfileYaws.yaws(for: chair, zone: zone, in: room, layout: layout, profile: Self.angled)
        let toward = (tv.position - chair.position).normalized
        let facing = yaws.filter { Vec2(x: 0, z: 1).rotated(byDegrees: $0).distance(to: toward) < 1e-9 }
        #expect(facing.count == 1, "\(yaws)")
        #expect(isClose(try #require(facing.first), 206.0, within: 0.05))
        #expect(yaws.count == 25)
        #expect(yaws == yaws.sorted())

        var diningChair = chair
        diningChair.kind = .diningChair
        #expect(
            ProfileYaws.yaws(for: diningChair, zone: zone, in: room, layout: layout, profile: Self.angled)
                == (0..<24).map { Double($0) * 15 })
    }

    /// A rug, a wall-mounted TV and a plant are not the furniture the profile turns: each keeps the room's yaws.
    @Test func aRugAndAWallItemKeepTheRoomsYaws() throws {
        let (room, layout) = try Self.livingRect()
        let zone = try Self.media(layout)
        let rug = try #require(layout.item("rug-1"))
        var wallTV = try #require(layout.item("tv-1"))
        wallTV.mount = .wall
        wallTV.elevation = 1.0
        let plant = try #require(layout.item("plant-1"))
        for item in [rug, wallTV, plant] {
            #expect(
                ProfileYaws.yaws(for: item, zone: zone, in: room, layout: layout, profile: Self.angled)
                    == room.directions.yaws, "\(item.id)")
        }
    }

    /// A TV stand in the media zone at (3.5, 3.0), off the TV's axis, takes the 15° steps but not its bearing to the TV,
    /// about 212.1°, 2.1° from the nearest step.
    @Test func aTVStandGetsStepsButNoFocalYaw() throws {
        let (room, layout) = try Self.livingRect()
        let stand = makeItem(
            id: "tv-stand-9", kind: .tvStand, width: 1.4, depth: 0.45, position: Vec2(x: 3.5, z: 3.0), zoneID: "media")
        let yaws = ProfileYaws.yaws(
            for: stand, zone: try Self.media(layout), in: room, layout: layout, profile: Self.angled)
        #expect(yaws == (0..<24).map { Double($0) * 15 }, "\(yaws)")
    }

    /// `RoomDirectionsTests.thirtyDegreeRoom` with its odd wall at 30.5°: the wall's yaws, 59.5°, 149.5°, 239.5° and
    /// 329.5°, lie 0.5° from the steps 60°, 150°, 240° and 330°, and the room's are kept.
    @Test func nearbyYawsMergeKeepingTheRooms() throws {
        // The wall from (5, 1.5) to (x, 0) runs at 30.5° when x = 5 − 1.5 / tan 30.5°.
        let end = 5 - 1.5 / tan(30.5 * Double.pi / 180)
        let room = try PreparedRoom(
            makeRoom(
                outline: [
                    Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 1.5), Vec2(x: end, z: 0),
                ],
                openings: [
                    Opening(
                        id: "door-1", kind: .door, wallID: "wall-2", offset: 1, width: 0.9, sillHeight: 0, height: 2)
                ]))
        let odd = room.directions.yaws.filter { yaw in
            [59.5, 149.5, 239.5, 329.5].contains { isClose(yaw, $0, within: 1e-6) }
        }
        #expect(odd.count == 4, "\(room.directions.yaws)")
        let chair = makeItem(id: "armchair-1", kind: .armchair, position: Vec2(x: 2.5, z: 2))
        let yaws = ProfileYaws.yaws(
            for: chair, zone: nil, in: room, layout: makeLayout(roomID: room.room.id), profile: Self.angled)
        #expect(odd.allSatisfy(yaws.contains), "\(yaws)")
        for step in [60.0, 150, 240, 330] {
            #expect(!yaws.contains { isClose($0, step, within: 1e-6) }, "\(step) in \(yaws)")
        }
        #expect(yaws.count == 24, "\(yaws)")
    }

    /// A chair whose bearing to its focal point is 359.6°, 0.4° short of the room's 0° across the wrap: it merges into 0°.
    @Test func aFocalYawNearTheWrapMergesIntoZero() throws {
        let (room, layout) = try Self.livingRect()
        let focal = Vec2(x: 2.0, z: 4.88)
        let bearing = 359.6 * Double.pi / 180
        let position = focal - Vec2(x: sin(bearing), z: cos(bearing)) * 2.5
        let chair = makeItem(id: "armchair-9", kind: .armchair, position: position, zoneID: "talk")
        let wall = try #require(room.room.walls.first { isClose($0.segment.distance(to: focal), 0, within: 1e-9) })
        let offset = (focal - wall.start).length
        let zone = Zone(id: "talk", purpose: .conversation, focalPoint: .wallPoint(wallID: wall.id, offset: offset))
        let yaws = ProfileYaws.yaws(for: chair, zone: zone, in: room, layout: layout, profile: Self.angled)
        #expect(yaws == (0..<24).map { Double($0) * 15 }, "\(yaws)")
    }

    /// The test room with one 30° wall among square walls, turned 10°: the 15° steps start from the main direction, the
    /// square walls' group, not from the length-weighted mean that the 30° wall pulls 2.96° off them.
    @Test func aRoomWithAThirtyDegreeWallStillStepsFromItsMainDirection() throws {
        let room = try PreparedRoom(try RoomDirectionsTests.turned(RoomDirectionsTests.thirtyDegreeRoom(), by: 10))
        let main = room.directions.mainDirection
        #expect(!isClose(main.truncatingRemainder(dividingBy: 15), 0, within: 1))
        let chair = makeItem(id: "armchair-1", kind: .armchair, position: Vec2(x: 2.5, z: 2))
        let yaws = ProfileYaws.yaws(
            for: chair, zone: nil, in: room, layout: makeLayout(roomID: room.room.id), profile: Self.angled)
        // The 30° wall's own four yaws lie 0.0007° from steps, so they merge with them and the room's are kept.
        #expect(yaws.count == 24, "\(yaws)")
        #expect(room.directions.yaws.allSatisfy(yaws.contains))
        let steps = (0..<24).map { RoomDirections.clean(90 - main + Double($0) * 15) }
        for step in steps {
            #expect(yaws.contains { RoomDirections.difference($0, step, period: 360) < 0.001 }, "\(step) in \(yaws)")
        }
    }
}
