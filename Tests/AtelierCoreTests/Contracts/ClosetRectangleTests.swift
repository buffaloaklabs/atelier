import Foundation
import Testing

@testable import AtelierCore

/// A closet as four lengths behind its door (decision 1436), over `bedroom-closets`: wall-3 runs from (3.66, 3.96) to
/// (3.66, 0), wall-4 from (3.66, 0) to (0, 0).
struct ClosetRectangleTests {
    let room: Room
    let closet1: Closet
    let closet2: Closet

    init() throws {
        room = try fixtureCatalog.room("bedroom-closets")
        closet1 = try #require(room.closet("closet-1"))
        closet2 = try #require(room.closet("closet-2"))
    }

    static func isClose(_ rectangle: ClosetRectangle?, _ expected: ClosetRectangle, within tolerance: Double = 1e-9)
        -> Bool
    {
        guard let rectangle else { return false }
        return [\ClosetRectangle.left, \.width, \.depth, \.wall].allSatisfy {
            abs(rectangle[keyPath: $0] - expected[keyPath: $0]) <= tolerance
        }
    }

    static func sameCorners(_ outline: [Vec2], _ expected: [Vec2]) -> Bool {
        outline.count == expected.count
            && expected.allSatisfy { corner in outline.contains { $0.distance(to: corner) < 1e-9 } }
    }

    // MARK: Reading a closet

    @Test func theFixturesClosetsReadAsRectangles() {
        #expect(
            Self.isClose(
                ClosetRectangle(closet1, in: room), ClosetRectangle(left: 0.15, width: 1.82, depth: 0.61, wall: 0.114)))
        #expect(
            Self.isClose(
                ClosetRectangle(closet2, in: room), ClosetRectangle(left: 0.20, width: 1.60, depth: 1.80, wall: 0.114)))
    }

    @Test(arguments: 0..<4, [false, true])
    func itReadsTheSameFromAnyCorner(first: Int, clockwise: Bool) {
        var closet = closet1
        closet.outline = Array(closet1.outline[first...] + closet1.outline[..<first])
        if clockwise { closet.outline.reverse() }
        #expect(
            Self.isClose(
                ClosetRectangle(closet, in: room), ClosetRectangle(left: 0.15, width: 1.82, depth: 0.61, wall: 0.114)))
    }

    @Test func aRectangleReadBackIsTheOneBuilt() throws {
        for closet in [closet1, closet2] {
            let read = try #require(ClosetRectangle(closet, in: room))
            let outline = try #require(read.outline(behind: closet.openingIDs[0], in: room))
            #expect(Self.sameCorners(outline, closet.outline))
            var built = closet
            built.outline = outline
            #expect(Self.isClose(ClosetRectangle(built, in: room), read))
            // Its corners already run counterclockwise, so validation keeps them as they are.
            #expect(built.polygon.normalized().vertices == outline)
        }
    }

    @Test func aRectangleReadsBackBehindAWallAtAnAngle() throws {
        // bedroom-closets turned 30° about the origin.
        var turned = room
        turned.outline = room.outline.map { $0.rotated(byDegrees: 30) }
        for index in turned.walls.indices {
            turned.walls[index].start = room.walls[index].start.rotated(byDegrees: 30)
            turned.walls[index].end = room.walls[index].end.rotated(byDegrees: 30)
        }
        let rectangle = ClosetRectangle(left: 0.3, width: 2, depth: 0.7, wall: 0.1)
        var closet = closet1
        closet.outline = try #require(rectangle.outline(behind: "closetDoor-1", in: turned))
        #expect(Self.isClose(ClosetRectangle(closet, in: turned), rectangle))
    }

    @Test func anLShapeOrASkewedFaceIsNoRectangle() {
        var closet = closet1
        closet.outline = [
            Vec2(x: 3.774, z: 3.81), Vec2(x: 4.384, z: 3.81), Vec2(x: 4.384, z: 2.6), Vec2(x: 4.984, z: 2.6),
            Vec2(x: 4.984, z: 1.99), Vec2(x: 3.774, z: 1.99),
        ]
        #expect(ClosetRectangle(closet, in: room) == nil)

        /// closet-1 with one corner of its front face moved out by `skew` meters.
        func skewed(by skew: Double) -> Closet {
            var closet = closet1
            closet.outline[0].x += skew
            return closet
        }
        #expect(ClosetRectangle(skewed(by: 1.82 * tan(2 * .pi / 180)), in: room) == nil)
        #expect(ClosetRectangle(skewed(by: 0.0015), in: room) == nil)
        #expect(ClosetRectangle(skewed(by: 0.0005), in: room) != nil)
        // Turned 2° as a whole: a rectangle, but not square to its wall.
        closet.outline = closet1.outline.map { closet1.outline[0] + ($0 - closet1.outline[0]).rotated(byDegrees: 2) }
        #expect(ClosetRectangle(closet, in: room) == nil)
    }

    /// The importer rounds to 0.1 mm, which can leave a vertex in the middle of a side just off it.
    @Test func aFifthVertexAHairOffAnEdgeIsNoCorner() throws {
        var closet = closet1
        let middle = (closet1.outline[0] + closet1.outline[1]) * 0.5
        let along = (closet1.outline[1] - closet1.outline[0]).normalized
        let across = along.rotated(byDegrees: 90)
        closet.outline.insert(middle + across * 0.0001, at: 1)
        #expect(closet.polygon.normalized().vertices.count == 5)
        let read = try #require(ClosetRectangle(closet, in: room))
        #expect(Self.isClose(read, ClosetRectangle(left: 0.15, width: 1.82, depth: 0.61, wall: 0.114), within: 1e-3))
        closet.outline[1] = middle + across * 0.01
        #expect(ClosetRectangle(closet, in: room) == nil)
    }

    @Test func anOutlineThatCrossesItselfIsNoRectangle() {
        var closet = closet1
        closet.outline.swapAt(1, 2)
        #expect(ClosetRectangle(closet, in: room) == nil)
    }

    @Test func aClosetWithDoorsOnTwoWallsIsNoRectangle() throws {
        let notched = try ClosetDrawingTests.roomWithNotchCloset()
        var closet = try #require(notched.closet("closet-1"))
        #expect(ClosetRectangle(closet, in: notched) == nil)
        closet.openingIDs = ["closetDoor-1"]
        #expect(ClosetRectangle(closet, in: notched) != nil)
        // Two doors on one wall are fine; the lengths are measured from the first.
        let hall = ClosetSamples.hallWithCloset()
        #expect(
            Self.isClose(
                ClosetRectangle(ClosetSamples.hallCloset(), in: hall),
                ClosetRectangle(left: 1.6, width: 3, depth: 2, wall: 0.12)))
        #expect(ClosetRectangle(ClosetSamples.hallCloset(openingIDs: ["door-6", "door-99"]), in: hall) == nil)
        #expect(ClosetRectangle(ClosetSamples.hallCloset(openingIDs: []), in: hall) == nil)
    }

    // MARK: Building one

    @Test func leftIsTowardTheWallsEnd() throws {
        // closetDoor-1 is at offset 0.3, 1.52 wide: from 0.40 to 2.22 along wall-3.
        let rectangle = ClosetRectangle(left: 0.40, width: 1.82, depth: 0.61, wall: 0.114)
        let corners = [
            Vec2(x: 3.774, z: 3.56), Vec2(x: 3.774, z: 1.74), Vec2(x: 4.384, z: 1.74), Vec2(x: 4.384, z: 3.56),
        ]
        let behind = try #require(rectangle.outline(behind: "closetDoor-1", in: room))
        #expect(Self.sameCorners(behind, corners))
        #expect(rectangle.outline(onWall: "wall-3", offset: 0.3, doorWidth: 1.52, in: room) == behind)
        #expect(rectangle.outline(behind: "door-99", in: room) == nil)
        #expect(rectangle.outline(onWall: "wall-9", offset: 0.3, doorWidth: 1.52, in: room) == nil)
        // The left of someone in the room facing the wall: a quarter turn counterclockwise from the way they face.
        let wall = try #require(room.wall("wall-3"))
        let facing = -wall.inwardNormal
        #expect(facing.rotated(byDegrees: 90).distance(to: wall.segment.direction) < 1e-9)
    }

    @Test func theStandardRectangleCentersTheDoor() {
        let standard = ClosetRectangle.standard(doorWidth: 1.52)
        #expect(Self.isClose(standard, ClosetRectangle(left: 0.1524, width: 1.8248, depth: 0.61, wall: 0.114)))
        #expect(abs(standard.width - 1.52 - 2 * standard.left) < 1e-9)
        #expect(Length.feetAndInches(Closet.standardNewDoorWidth) == "2′ 6″")
        #expect(Length.feetAndInches(Closet.standardDepth) == "2′ 0″")
        #expect(Length.feetAndInches(Closet.standardWallThickness) == "0′ 4½″")
        #expect(Length.feetAndInches(Closet.standardExtraWidth) == "1′ 0″")
    }

    // MARK: What it reaches into

    @Test func aRectangleMayRunPastTheRoomsCorner() throws {
        // wall-4 ends at x = 0; the closet runs on to x = −0.8.
        let rectangle = ClosetRectangle(left: 1.0, width: 2.4, depth: 1.80, wall: 0.114)
        let outline = try #require(rectangle.outline(behind: "closetDoor-2", in: room))
        #expect(abs((outline.map(\.x).min() ?? 0) - -0.8) < 1e-9)
        #expect(room.closetConflict(of: outline, replacing: "closet-2") == nil)
        var changed = room
        changed.closets?[1].outline = outline
        #expect(throws: Never.self) { try changed.validated() }
    }

    @Test func conflictsNameTheRoomOrTheOtherCloset() throws {
        let intoRoom = try #require(
            ClosetRectangle(left: 0.15, width: 1.82, depth: 0.61, wall: -0.30)
                .outline(behind: "closetDoor-1", in: room))
        #expect(room.closetConflict(of: intoRoom, replacing: nil) == .room)
        #expect(room.closetConflict(of: closet1.outline, replacing: nil) == .closet(id: "closet-1"))
        #expect(room.closetConflict(of: closet1.outline, replacing: "closet-1") == nil)
        #expect(room.closetConflict(of: closet2.outline, replacing: "closet-1") == .closet(id: "closet-2"))
        // The room is named first, and an outline of either winding is read.
        let both = [Vec2(x: 3, z: 1.99), Vec2(x: 4.384, z: 1.99), Vec2(x: 4.384, z: 3.81), Vec2(x: 3, z: 3.81)]
        #expect(room.closetConflict(of: both, replacing: nil) == .room)
        #expect(room.closetConflict(of: both.reversed(), replacing: "closet-1") == .room)
        // A centimeter into the room is allowed, as validation allows it.
        let touching = try #require(
            ClosetRectangle(left: 0.15, width: 1.82, depth: 0.61, wall: -0.009)
                .outline(behind: "closetDoor-1", in: room))
        #expect(room.closetConflict(of: touching, replacing: "closet-1") == nil)
        #expect(room.closetConflict(of: [], replacing: nil) == nil)
    }
}
