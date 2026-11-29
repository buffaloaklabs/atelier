import Foundation
import Testing

@testable import AtelierCore

/// The room's allowed directions (`RoomDirections`), what snapping does with them, and what "against a wall" means.
struct RoomDirectionsTests {
    static let eight: [Double] = [0, 45, 90, 135, 180, 225, 270, 315]

    /// How far `yaw` lies from the nearest multiple of 45°.
    static func offSquare(_ yaw: Double) -> Double {
        let rest = yaw.truncatingRemainder(dividingBy: 45)
        return min(abs(rest), 45 - abs(rest))
    }

    /// `room` turned counterclockwise, as seen from above, by `degrees` about its outline's centroid. Openings keep
    /// their offsets along their walls.
    static func turned(_ room: Room, by degrees: Double) throws -> Room {
        let center = room.outlinePolygon.centroid
        func turn(_ point: Vec2) -> Vec2 { center + (point - center).rotated(byDegrees: degrees) }
        var turned = room
        turned.outline = room.outline.map(turn)
        turned.walls = room.walls.map { wall in
            var wall = wall
            wall.start = turn(wall.start)
            wall.end = turn(wall.end)
            return wall
        }
        return try turned.validated()
    }

    static func expectYaws(
        _ yaws: [Double], _ expected: [Double], within tolerance: Double = 1e-6,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(yaws.count == expected.count, "\(yaws)", sourceLocation: sourceLocation)
        for (yaw, want) in zip(yaws, expected) {
            #expect(
                isClose(yaw, want, within: tolerance), "\(yaws) against \(expected)", sourceLocation: sourceLocation)
        }
    }

    @Test func aRectangularRoomHasEightDirections() throws {
        let room = try fixtureCatalog.room("living-rect")
        Self.expectYaws(RoomDirections(room).yaws, Self.eight)
        let turned = try Self.turned(room, by: 0.3)
        Self.expectYaws(RoomDirections(turned).yaws, Self.eight.map { $0 + 0.3 })
    }

    @Test func theBayRoomHasEightDirections() throws {
        let room = try fixtureCatalog.room("bedroom-bay")
        // The bay's two 45° walls give the same directions as the 45° steps from the room's main direction.
        #expect(room.wall("wall-3").map { abs($0.segment.direction.x) } ?? 0 > 0.7)
        #expect(room.wall("wall-5").map { abs($0.segment.direction.x) } ?? 0 > 0.7)
        Self.expectYaws(RoomDirections(room).yaws, Self.eight)
    }

    /// A wall at exactly 45° to the others lies a quarter turn's half from them both ways round, so the gap before it
    /// and after it are equal. Its group must still stand apart: it once joined the square walls' group across the
    /// wrap of the quarter turn and turned every direction 7.9° off the walls.
    @Test func aWallAtExactlyFortyFiveDegreesStandsApart() throws {
        let room = makeRoom(outline: [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 3), Vec2(x: 3, z: 6), Vec2(x: 7, z: 6), Vec2(x: 7, z: 0),
        ])
        let directions = RoomDirections(room)
        Self.expectYaws(directions.yaws, Self.eight)
        #expect(
            isClose(directions.mainDirection, 0, within: 1e-9) || isClose(directions.mainDirection, 90, within: 1e-9))
    }

    static func thirtyDegreeRoom() throws -> Room {
        try makeRoom(
            outline: [
                Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 1.5), Vec2(x: 2.402, z: 0),
            ],
            openings: [
                Opening(id: "door-1", kind: .door, wallID: "wall-2", offset: 1, width: 0.9, sillHeight: 0, height: 2)
            ]
        ).validated()
    }

    @Test func aThirtyDegreeWallAddsFourDirections() throws {
        let room = try Self.thirtyDegreeRoom()
        let directions = RoomDirections(room)
        // The wall's end at x = 2.402 puts it 0.0007° off 30°.
        Self.expectYaws(directions.yaws, [0, 45, 60, 90, 135, 150, 180, 225, 240, 270, 315, 330], within: 0.001)
        #expect(isClose(directions.mainDirection, 0, within: 1e-6), "\(directions.mainDirection)")
        // The length-weighted mean that `alignment` reads is pulled 2.96° off the room's other walls by the one odd
        // wall, which is why the main direction is not the mean.
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let mean = try #require(context.dominantWallDirection)
        #expect(isClose(atan2(mean.z, mean.x) * 180 / .pi, 2.96, within: 0.01))
    }

    /// Each wall group's four square yaws, without the 45° steps from the main direction.
    @Test func squareYawsAreEachGroupsFourYaws() throws {
        Self.expectYaws(RoomDirections(try fixtureCatalog.room("living-rect")).squareYaws, [0, 90, 180, 270])
        // The bay's 45° walls are a group of their own, so its square yaws are every 45° step.
        Self.expectYaws(RoomDirections(try fixtureCatalog.room("bedroom-bay")).squareYaws, Self.eight)
        Self.expectYaws(
            RoomDirections(try Self.thirtyDegreeRoom()).squareYaws, [0, 60, 90, 150, 180, 240, 270, 330], within: 0.001)
    }

    /// `living-rect` with the corner between wall-2 and wall-3, (4.27, 4.88), moved 0.037 m along +z: wall-2 turns by
    /// 0.5°, and wall-3 stays square.
    static func offSquareLivingRect() throws -> Room {
        var room = try fixtureCatalog.room("living-rect")
        let corner = Vec2(x: 4.27, z: 4.88)
        let moved = Vec2(x: 4.27, z: 4.917)
        room.outline = room.outline.map { isClose($0, corner) ? moved : $0 }
        room.walls = room.walls.map { wall in
            var wall = wall
            if isClose(wall.start, corner) { wall.start = moved }
            if isClose(wall.end, corner) { wall.end = moved }
            return wall
        }
        return try room.validated()
    }

    @Test func nearDuplicatesMerge() throws {
        let room = try Self.offSquareLivingRect()
        let turn = try #require(room.wall("wall-2")).segment.direction
        #expect(isClose(abs(atan2(turn.z, turn.x) * 180 / .pi), 0.4964, within: 0.001))
        // One group of four walls, its direction their length-weighted mean: 0.4964° × 4.27 m of 18.34 m, 0.116° off
        // square.
        let yaws = RoomDirections(room).yaws
        #expect(yaws.count == 8, "\(yaws)")
        #expect(yaws.allSatisfy { isClose(Self.offSquare($0), 0.1156, within: 0.001) }, "\(yaws)")
    }

    /// A 5 × 4 m rectangle with a door, `wall-<turned>` turned 0.5° by moving its end along the next wall, which stays
    /// as it was.
    static func rectangle(turning turned: Int?) throws -> Room {
        var outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)]
        if let turned {
            let start = outline[turned - 1]
            let end = outline[turned % 4]
            let next = (outline[(turned + 1) % 4] - end).normalized
            outline[turned % 4] = end + next * (start.distance(to: end) * tan(0.5 * .pi / 180))
        }
        return try makeRoom(
            outline: outline,
            openings: [
                Opening(id: "door-1", kind: .door, wallID: "wall-2", offset: 1.5, width: 0.9, sillHeight: 0, height: 2)
            ]
        ).validated()
    }

    /// The chunk B review's finding 3: with one wall 0.5° off, whichever it is, the room keeps eight directions that
    /// follow the square walls' length, never the turned wall's own direction.
    @Test(arguments: [1, 2, 3, 4])
    func oneWallSlightlyOffDoesNotTurnTheRoom(turned: Int) throws {
        let room = try Self.rectangle(turning: turned)
        let wall = try #require(
            room.walls.first { abs(misalignment(of: $0.segment.direction, with: Vec2(x: 1, z: 0)) - 0.5) < 0.01 })
        let share = wall.length / room.walls.reduce(0) { $0 + $1.length }
        let yaws = RoomDirections(room).yaws
        #expect(yaws.count == 8, "\(yaws)")
        #expect(yaws.allSatisfy { isClose(Self.offSquare($0), 0.5 * share, within: 0.002) }, "wall-\(turned): \(yaws)")
    }

    /// Every wall off square by a different amount, up to 0.5°: still eight directions, near square.
    @Test func everyWallSlightlyOffKeepsEightDirections() throws {
        let room = try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0.02, z: 4), Vec2(x: 5.03, z: 4.01), Vec2(x: 5, z: -0.015)],
            openings: [
                Opening(id: "door-1", kind: .door, wallID: "wall-2", offset: 1.5, width: 0.9, sillHeight: 0, height: 2)
            ]
        ).validated()
        let offsets = room.walls.map { misalignment(of: $0.segment.direction, with: Vec2(x: 1, z: 0)) }
        #expect(Set(offsets.map { ($0 * 1000).rounded() }).count == 4, "\(offsets)")
        #expect(offsets.allSatisfy { $0 > 0.1 && $0 <= 0.5 }, "\(offsets)")
        let yaws = RoomDirections(room).yaws
        #expect(yaws.count == 8, "\(yaws)")
        #expect(yaws.allSatisfy { Self.offSquare($0) < 0.5 }, "\(yaws)")
    }

    @Test func snappingTurnsToTheNearestWithinTheTolerance() throws {
        let directions = RoomDirections(try fixtureCatalog.room("living-rect"))
        #expect(directions.snapped(3) == 0)
        #expect(directions.snapped(357) == 0)
        #expect(directions.snapped(42) == 45)
        #expect(directions.snapped(8) == 0)
        #expect(directions.snapped(8.1) == nil)
        #expect(directions.snapped(20) == nil)
        #expect(directions.snapped(0) == nil)
        let nearest = directions.nearest(to: 357)
        #expect(nearest.yaw == 0 && isClose(nearest.difference, 3))
        // Halfway between two allowed yaws, the smaller one wins.
        #expect(directions.nearest(to: 22.5).yaw == 0)
        #expect(directions.nearest(to: 337.5).yaw == 0)
    }

    @Test func snapToleranceIsAlignmentsAcceptableLimit() {
        #expect(RoomDirections.snapTolerance == RuleConstants.standard.alignmentAcceptable.upperBound)
        #expect(RoomDirections.mergeTolerance == RuleConstants.standard.alignmentIdeal.upperBound / 3)
    }

    @Test func facingSnapsTheBearing() throws {
        let directions = RoomDirections(try fixtureCatalog.room("living-rect"))
        #expect(directions.facing(from: Vec2(x: 1, z: 1), toward: Vec2(x: 1, z: 4)) == 0)
        #expect(directions.facing(from: Vec2(x: 1, z: 1), toward: Vec2(x: 1.3, z: 4)) == 0)
        #expect(directions.facing(from: Vec2(x: 1, z: 1), toward: Vec2(x: 3, z: 3)) == 45)
    }

    /// A bookshelf `width` wide and 0.35 m deep with its back `gap` off `wall` (negative: into it), `along` meters from
    /// the wall's start to the middle of its back, turned `turn` degrees from `yaw(backTo:)`.
    static func bookshelf(
        on wall: Wall, gap: Double = 0, along: Double, turn: Double = 0, width: Double = 1.0
    ) -> PlacedItem {
        let depth = 0.35
        let yaw = Angle.normalized(RoomDirections.yaw(backTo: wall) + turn)
        let back = wall.segment.point(at: along) + wall.inwardNormal * gap
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: yaw)
        return makeItem(
            id: "bookshelf-1", kind: .bookshelf, size: ItemSize(width: width, depth: depth, height: 1.8),
            position: back + forward * (depth / 2), yawDegrees: yaw)
    }

    @Test func againstAWallMeansTheBackIsParallel() throws {
        let room = try fixtureCatalog.room("living-rect")
        let wall = try #require(room.wall("wall-1"))
        let constants = RuleConstants.standard
        #expect(isClose(RoomDirections.yaw(backTo: wall), 90))
        func against(_ item: PlacedItem) -> Bool { RoomDirections.isAgainst(item, wall, constants: constants) }
        #expect(against(Self.bookshelf(on: wall, along: 1)))
        #expect(!against(Self.bookshelf(on: wall, along: 1, turn: 2)))
        #expect(against(Self.bookshelf(on: wall, gap: 0.07, along: 1)))
        #expect(!against(Self.bookshelf(on: wall, gap: 0.09, along: 1)))
        #expect(against(Self.bookshelf(on: wall, gap: -0.005, along: 1)))
        #expect(!against(Self.bookshelf(on: wall, along: wall.length - 0.3)))
        // Against one wall is not against another.
        let other = try #require(room.wall("wall-3"))
        #expect(!RoomDirections.isAgainst(Self.bookshelf(on: wall, along: 1), other, constants: constants))

        let bay = try fixtureCatalog.room("bedroom-bay")
        let diagonal = try #require(bay.wall("wall-5"))
        let shelf = Self.bookshelf(on: diagonal, along: diagonal.length / 2, width: 0.7)
        #expect(RoomDirections.isAgainst(shelf, diagonal, constants: constants))
        #expect(RoomDirections(bay).yaws.contains { isClose($0, shelf.yawDegrees, within: 1e-6) })
    }
}

extension RoomDirectionsTests {
    /// Re-review N8: a room whose one side is an arc of 20 walls 0.6 m long, each 0.9° from the last, closed by three
    /// square walls. Chained within 1°, the whole arc and the square walls made one group whose mean lay 3° off the
    /// square walls, leaving one arc wall 14° from any allowed yaw. With a group spanning at most 2° the square walls keep
    /// 0°, and every wall lies near an allowed yaw.
    @Test func anArcOfShortWallsDoesNotPullTheRoomOffSquare() throws {
        var outline = [Vec2(x: 0, z: 0)]
        for step in 1...20 {
            let angle = 0.9 * Double(step) * .pi / 180
            outline.append(outline[outline.count - 1] + Vec2(x: cos(angle), z: sin(angle)) * 0.6)
        }
        let end = outline[outline.count - 1]
        outline += [Vec2(x: end.x, z: end.z + 4), Vec2(x: 0, z: end.z + 4)]
        let room = try makeRoom(
            outline: outline,
            openings: [
                Opening(id: "door-1", kind: .door, wallID: "wall-22", offset: 1, width: 0.9, sillHeight: 0, height: 2)
            ]
        ).validated()
        let directions = RoomDirections(room)
        #expect(directions.yaws.contains { Self.offSquare($0) < 0.3 }, "\(directions.yaws)")
        for wall in room.walls {
            let yaw = RoomDirections.yaw(backTo: wall)
            #expect(directions.nearest(to: yaw).difference < 2.5, "\(wall.id) at \(yaw): \(directions.yaws)")
        }
    }
}
