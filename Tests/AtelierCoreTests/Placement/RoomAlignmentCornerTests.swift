import Foundation
import Testing

@testable import AtelierCore

/// Aligning a room's plan to the floor from two corners (decision 520).
struct RoomAlignmentCornerTests {
    static let truth = AlignmentTransform(yawDegrees: 37.5, translation: Vec2(x: -1.3, z: 4.2))

    static func expectSame(
        _ found: AlignmentTransform, _ expected: AlignmentTransform, within meters: Double = 1e-9,
        degrees: Double = 1e-9, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let yawDifference = found.distance(to: expected, at: .zero).degrees
        #expect(
            yawDifference <= degrees, "yaw \(found.yawDegrees) against \(expected.yawDegrees)",
            sourceLocation: sourceLocation)
        #expect(
            isClose(found.translation, expected.translation, within: meters),
            "translation \(found.translation) against \(expected.translation)", sourceLocation: sourceLocation)
    }

    @Test func yawFollowsTheFrame() {
        #expect(isClose(RoomAlignment.yaw(from: Vec2(x: 0, z: 1), to: Vec2(x: 1, z: 0)), 90))
        #expect(isClose(RoomAlignment.yaw(from: Vec2(x: 1, z: 0), to: Vec2(x: 0, z: 1)), 270))
        #expect(isClose(RoomAlignment.yaw(from: Vec2(x: 0, z: 1), to: Vec2(x: 0, z: 1)), 0))
    }

    @Test func aTransformTurnsThenSlides() {
        let transform = AlignmentTransform(yawDegrees: 90, translation: Vec2(x: 2, z: 3))
        #expect(isClose(transform.apply(Vec2(x: 0, z: 1)), Vec2(x: 3, z: 3)))
        let point = Vec2(x: 1.2, z: -0.4)
        #expect(isClose(transform.inverse.apply(transform.apply(point)), point))
        #expect(isClose(transform.apply(transform.inverse.apply(point)), point))
        let segment = transform.apply(Segment(a: .zero, b: Vec2(x: 0, z: 1)))
        #expect(isClose(segment.a, Vec2(x: 2, z: 3)) && isClose(segment.b, Vec2(x: 3, z: 3)))
        #expect(AlignmentTransform(yawDegrees: -90, translation: .zero).yawDegrees == 270)
    }

    @Test func nudgesTurnAboutThePivotAndSlide() {
        let transform = Self.truth
        let roomPoint = Vec2(x: 2, z: 1.5)
        let pivot = transform.apply(roomPoint)
        let turned = transform.turned(byDegrees: RoomAlignment.nudgeTurnDegrees, about: pivot)
        #expect(isClose(turned.apply(roomPoint), pivot))
        #expect(isClose(turned.yawDegrees, transform.yawDegrees + 0.5))
        #expect(isClose(turned.distance(to: transform, at: roomPoint).degrees, 0.5))

        let slid = transform.slid(by: Vec2(x: RoomAlignment.nudgeSlide, z: 0))
        for point in [Vec2.zero, roomPoint, Vec2(x: -3, z: 7)] {
            #expect(isClose(slid.apply(point) - transform.apply(point), Vec2(x: 0.01, z: 0)))
        }
        #expect(isClose(slid.distance(to: transform, at: roomPoint).meters, 0.01))
    }

    @Test func cornersListEveryOutlineVertexWithItsWalls() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let corners = RoomAlignment.corners(of: room)
        #expect(corners.count == room.outline.count)
        #expect(Set(corners.map(\.vertex)) == Set(room.outline))
        for corner in corners {
            #expect(corner.wallIDs.count == 2)
            let incoming = try #require(room.wall(corner.wallIDs[0]))
            let outgoing = try #require(room.wall(corner.wallIDs[1]))
            #expect(incoming.end == corner.vertex && outgoing.start == corner.vertex)
        }
        let reflex = corners.filter(\.isReflex)
        #expect(reflex.count == 1)
        #expect(reflex.first?.vertex == Vec2(x: 3.5, z: 2))
    }

    @Test func twoCornersRecoverAKnownTransform() throws {
        let room = try fixtureCatalog.room("living-rect")
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        let plan = [first.vertex, second.vertex]
        let alignment = try RoomAlignment.fromCorners(plan: plan, world: plan.map(Self.truth.apply))
        Self.expectSame(alignment.transform, Self.truth)
        #expect(isClose(alignment.distanceDifference, 0))
        #expect(!alignment.needsCheck)
    }

    @Test func twoCornersSayHowFarTheRoomDiffersFromThePlan() throws {
        let room = try fixtureCatalog.room("living-rect")
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        let plan = [first.vertex, second.vertex]
        let world = plan.map(Self.truth.apply)
        let along = (world[1] - world[0]).normalized
        for (pushed, needsCheck, closeness) in [(0.04, false, 0.02), (0.12, true, 0.06)] {
            let apart = [world[0] - along * (pushed / 2), world[1] + along * (pushed / 2)]
            let alignment = try RoomAlignment.fromCorners(plan: plan, world: apart)
            #expect(isClose(alignment.distanceDifference, pushed, within: 1e-9))
            #expect(alignment.needsCheck == needsCheck)
            for (planCorner, worldCorner) in zip(plan, apart) {
                #expect(isClose(alignment.transform.apply(planCorner), worldCorner, within: closeness + 1e-9))
            }
        }
    }

    @Test func cornersCloserThanAMeterAreRefused() {
        let far = [Vec2(x: 0, z: 0), Vec2(x: 3, z: 0)]
        #expect(throws: CornerAlignmentError.tooClose(meters: 0.9)) {
            try RoomAlignment.fromCorners(plan: [Vec2(x: 0, z: 0), Vec2(x: 0.9, z: 0)], world: far)
        }
        #expect(throws: CornerAlignmentError.tooClose(meters: 0.8)) {
            try RoomAlignment.fromCorners(plan: far, world: [Vec2(x: 5, z: 0), Vec2(x: 5, z: 0.8)])
        }
        for bad in [Vec2(x: .nan, z: 0), Vec2(x: 0, z: .infinity), Vec2(x: 1001, z: 0)] {
            #expect(throws: CornerAlignmentError.invalidPoint) {
                try RoomAlignment.fromCorners(plan: far, world: [bad, Vec2(x: 3, z: 3)])
            }
            #expect(throws: CornerAlignmentError.invalidPoint) {
                try RoomAlignment.fromCorners(plan: [far[0], bad], world: far)
            }
        }
        #expect(throws: CornerAlignmentError.needTwoCorners) {
            try RoomAlignment.fromCorners(plan: [far[0]], world: [far[0]])
        }
    }

    @Test func aReflexCornerAligns() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let corners = RoomAlignment.corners(of: room)
        let reflex = try #require(corners.first { $0.isReflex })
        let farthest = try #require(
            corners.max { $0.vertex.distance(to: reflex.vertex) < $1.vertex.distance(to: reflex.vertex) })
        let plan = [reflex.vertex, farthest.vertex]
        let alignment = try RoomAlignment.fromCorners(plan: plan, world: plan.map(Self.truth.apply))
        Self.expectSame(alignment.transform, Self.truth)
        #expect(!alignment.needsCheck)
    }

    @Test func theDefaultPairIsTheLongestWallsEnds() throws {
        let room = try fixtureCatalog.room("living-rect")
        let longest = try #require(room.walls.max { $0.length < $1.length })
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        #expect(first.vertex == longest.start && second.vertex == longest.end)
        #expect(first.wallIDs.last == longest.id && second.wallIDs.first == longest.id)
    }

    /// Two corners pinched the wrong way round turn the plan 180° about their middle; against detected walls the
    /// other order fits better, and the alignment says so (the Phase 1 review's I3).
    @Test func cornersPinchedInTheWrongOrderAreFlagged() throws {
        let room = try fixtureCatalog.room("living-rect")
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        let plan = [first.vertex, second.vertex]
        let world = plan.map(Self.truth.apply)
        let walls = (AlignmentPlan(room: room), DetectedWalls.seen(room, through: Self.truth))

        let right = try RoomAlignment.fromCorners(plan: plan, world: world, walls: walls)
        #expect(!right.orderInDoubt && !right.needsCheck)
        let wrong = try RoomAlignment.fromCorners(plan: plan, world: [world[1], world[0]], walls: walls)
        #expect(wrong.orderInDoubt && wrong.needsCheck)
        // With no walls seen there is nothing to tell the orders apart by.
        let unseen = try RoomAlignment.fromCorners(plan: plan, world: [world[1], world[0]], walls: (walls.0, []))
        #expect(!unseen.orderInDoubt && !unseen.needsCheck)
    }
}
