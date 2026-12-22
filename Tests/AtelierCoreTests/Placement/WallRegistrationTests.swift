import Foundation
import Testing

@testable import AtelierCore

/// A wall piece's pose from two pinched corners, and its fill on the wall (decision 1297).
struct WallRegistrationTests {
    @Test func theArtTargetIsTheFixtures() throws {
        let target = try artTarget()
        #expect(target.size.width == 1.2 && target.size.height == 0.6)
        #expect(isClose(target.pose.center, Vec2(x: 0.02, z: 2.13)))
        #expect(target.pose.yawDegrees == 90 && target.pose.elevation == 1.3 && target.pose.tiltDegrees == 0)
        #expect(target.wallID != nil)
        #expect(isClose(WallPieceFace(target: target).viewerRight, Vec2(x: 0, z: -1)))
    }

    @Test func aLevelPieceAtItsTargetReadsZero() throws {
        let target = try artTarget()
        // Top-left: z = 2.13 + 0.6, 1.9 m up. Bottom-right: z = 2.13 − 0.6, 1.3 m up.
        let found = try WallRegistration.pose(
            from: [SIMD3(0, 1.9, 2.73), SIMD3(0, 1.3, 1.53)], target: target)
        let error = PlacementError.between(target: target.pose, measured: found.pose)
        #expect(error.distance < 1e-9 && abs(error.rise ?? 1) < 1e-9 && abs(error.tiltDegrees ?? 1) < 1e-9)
        #expect(abs(error.turnDegrees ?? 1) < 1e-9)
        #expect(!found.needsCheck && !found.orderInDoubt)
        #expect(isClose(found.lengthDifference ?? .nan, 0, within: 1e-9))
    }

    @Test func threeInchesLowAndTwoRightReadsRaiseAndLeft() throws {
        let target = try artTarget()
        // 0.0762 lower, and 0.0508 to the viewer's right, which is −z.
        let found = try WallRegistration.pose(
            from: [SIMD3(0, 1.8238, 2.6792), SIMD3(0, 1.2238, 1.4792)], target: target)
        let error = PlacementError.between(target: target.pose, measured: found.pose)
        #expect(isClose(error.rise ?? .nan, 0.0762, within: 1e-9))
        #expect(isClose(error.slide.dot(WallPieceFace(target: target).viewerRight), -0.0508, within: 1e-9))
    }

    @Test(arguments: [-4.0, 0.0, 3.0])
    func aTiltedPieceRoundTrips(tilt: Double) throws {
        let target = try artTarget()
        let face = WallPieceFace(target: target)
        let real = PlacementPose(
            center: target.pose.center + face.viewerRight * 0.3, yawDegrees: 90, elevation: 1.5, tiltDegrees: tilt)
        let points = WallRegistration.corners(of: real, target: target)
        #expect(points.count == 2)
        let found = try WallRegistration.pose(from: points, target: target)
        #expect(isClose((found.pose.center - face.origin).dot(face.viewerRight), 0.3, within: 1e-9))
        #expect(isClose((found.pose.center - face.origin).dot(Vec2(x: 1, z: 0)), 0, within: 1e-9))
        #expect(isClose(found.pose.elevation ?? .nan, 1.5, within: 1e-9))
        #expect(isClose(found.pose.tiltDegrees ?? .nan, tilt, within: 1e-9))
        #expect(!found.orderInDoubt && !found.needsCheck)
    }

    @Test func aPositiveTiltRaisesTheRightCorner() throws {
        // Counterclockwise as seen facing the piece: its right side rises.
        let target = try artTarget()
        let real = PlacementPose(center: target.pose.center, yawDegrees: 90, elevation: 1.3, tiltDegrees: 3)
        let points = WallRegistration.corners(of: real, target: target)
        let level = WallRegistration.corners(of: target.pose, target: target)
        #expect(points[1].y > level[1].y)
        #expect(points[0].y < level[0].y)
    }

    @Test func aPinchOffTheWallIsRefused() throws {
        let target = try artTarget()
        // The wall plane runs through the target's center at x = 0.02.
        #expect(throws: TouchError.offTheWall) {
            try WallRegistration.pose(from: [SIMD3(0.42, 1.9, 2.73), SIMD3(0.02, 1.3, 1.53)], target: target)
        }
        let found = try WallRegistration.pose(
            from: [SIMD3(0.22, 1.9, 2.73), SIMD3(0.02, 1.3, 1.53)], target: target)
        #expect(isClose(found.pose.center, target.pose.center, within: 1e-9))
        #expect(isClose(found.pose.elevation ?? .nan, 1.3, within: 1e-9))
        #expect(isClose(found.lengthDifference ?? .nan, 0, within: 1e-9))
    }

    @Test func aTargetWithNoWallIsRefused() throws {
        var target = try artTarget()
        target.wallID = nil
        #expect(throws: TouchError.noWall) {
            try WallRegistration.pose(from: [SIMD3(0, 1.9, 2.73), SIMD3(0, 1.3, 1.53)], target: target)
        }
    }

    @Test func refusalsComeInOrder() throws {
        var target = try artTarget()
        #expect(throws: TouchError.wrongCount) {
            try WallRegistration.pose(from: [SIMD3(0, 1.9, 2.73)], target: target)
        }
        #expect(throws: TouchError.notFinite) {
            try WallRegistration.pose(from: [SIMD3(.nan, 1.9, 2.73), SIMD3(5, 1.3, 1.53)], target: target)
        }
        #expect(throws: TouchError.pointsTooClose) {
            try WallRegistration.pose(from: [SIMD3(0, 1.6, 2.13), SIMD3(0, 1.61, 2.14)], target: target)
        }
        #expect(throws: TouchError.offTheWall) {
            try WallRegistration.pose(from: [SIMD3(1, 1.6, 2.13), SIMD3(0, 1.6, 2.13)], target: target)
        }
        target.wallID = nil
        #expect(throws: TouchError.noWall) {
            try WallRegistration.pose(from: [SIMD3(1, 1.6, 2.13), SIMD3(0, 1.6, 2.13)], target: target)
        }
    }

    @Test func swappedCornersAreFlagged() throws {
        let target = try artTarget()
        let found = try WallRegistration.pose(
            from: [SIMD3(0, 1.3, 1.53), SIMD3(0, 1.9, 2.73)], target: target)
        #expect(found.orderInDoubt)
        #expect(!found.needsCheck)
    }

    /// Wide, square and tall: only top-left then bottom-right reads without a flag.
    @Test(arguments: [(1.2, 0.6), (0.6, 0.6), (0.6, 1.2)])
    func eitherOrderOfTheOtherDiagonalIsFlagged(width: Double, height: Double) throws {
        var target = try artTarget()
        target.size.width = width
        target.size.height = height
        let face = WallPieceFace(target: target)
        let top = 1.3 + height
        let topLeft = face.point(s: -width / 2, h: top)
        let topRight = face.point(s: width / 2, h: top)
        let bottomLeft = face.point(s: -width / 2, h: 1.3)
        let bottomRight = face.point(s: width / 2, h: 1.3)
        func inDoubt(_ points: [SIMD3<Double>]) throws -> Bool {
            try WallRegistration.pose(from: points, target: target).orderInDoubt
        }
        #expect(try !inDoubt([topLeft, bottomRight]))
        #expect(try inDoubt([bottomRight, topLeft]))
        #expect(try inDoubt([topRight, bottomLeft]))
        #expect(try inDoubt([bottomLeft, topRight]))
    }

    @Test func aWrongDiagonalIsFlaggedByItsLength() throws {
        let target = try artTarget()
        // The real diagonal is √(1.2² + 0.6²); pinch 0.1 m short of it along the same line.
        let diagonal = (1.2 * 1.2 + 0.6 * 0.6).squareRoot()
        let shrink = (diagonal - 0.1) / diagonal
        let found = try WallRegistration.pose(
            from: [
                SIMD3(0, 1.6 + 0.3 * shrink, 2.13 + 0.6 * shrink), SIMD3(0, 1.6 - 0.3 * shrink, 2.13 - 0.6 * shrink),
            ],
            target: target)
        #expect(isClose(found.lengthDifference ?? .nan, -0.1, within: 1e-9))
        #expect(found.needsCheck)
        #expect(!found.orderInDoubt)
    }

    @Test func tiltPrecisionFollowsTheDiagonal() throws {
        let small = WallRegistration.tiltPrecisionDegrees(size: ItemSize(width: 1.2, depth: 0.04, height: 0.6))
        let expected = atan(2.0.squareRoot() * 0.02 / (1.2 * 1.2 + 0.6 * 0.6).squareRoot()) * 180 / .pi
        #expect(isClose(small, expected, within: 1e-12))
        #expect(isClose(small, 1.21, within: 0.01))
        #expect(small > PlacementConstants.placedTiltDegrees)
        let large = WallRegistration.tiltPrecisionDegrees(size: ItemSize(width: 2.0, depth: 0.05, height: 1.2))
        #expect(large < 1)
        #expect(!WallRegistration.resolvesTilt(size: ItemSize(width: 1.2, depth: 0.04, height: 0.6)))
        #expect(WallRegistration.resolvesTilt(size: ItemSize(width: 2.0, depth: 0.05, height: 1.2)))
        let target = try artTarget()
        let found = try WallRegistration.pose(
            from: [SIMD3(0, 1.9, 2.73), SIMD3(0, 1.3, 1.53)], target: target)
        #expect(found.tiltPrecisionDegrees == WallRegistration.tiltPrecisionDegrees(size: target.size))
    }

    @Test func theFacesBoxHasThePiecesCorners() throws {
        let target = try artTarget()
        let face = WallPieceFace(target: target)
        let real = PlacementPose(
            center: target.pose.center + face.viewerRight * 0.2, yawDegrees: 90, elevation: 1.4, tiltDegrees: 3)
        let box = face.box(of: real, size: target.size)
        #expect(isClose(box.center, Vec2(x: 0.2, z: 1.7)))
        let points = WallRegistration.corners(of: real, target: target).map { point in
            Vec2(x: (Vec2(x: point.x, z: point.z) - face.origin).dot(face.viewerRight), z: point.y)
        }
        for point in points {
            #expect(box.corners.contains { isClose($0, point, within: 1e-9) })
        }
    }

    @Test func theWallFillIsTheFacesOverlap() throws {
        let target = try artTarget()
        let face = WallPieceFace(target: target)
        let moved = PlacementPose(
            center: target.pose.center + face.viewerRight * 0.3, yawDegrees: 90, elevation: 1.3, tiltDegrees: 0)
        let fraction = PlacementFill.fraction(
            target: face.box(of: target.pose, size: target.size), measured: face.box(of: moved, size: target.size))
        #expect(isClose(fraction, 0.75, within: 1e-9))
    }

    @Test func aPointLiesInTheFacesPlane() throws {
        let target = try artTarget()
        let face = WallPieceFace(target: target)
        let point = face.point(s: 0.5, h: 1.7)
        #expect(isClose(point.x, 0.02) && isClose(point.y, 1.7) && isClose(point.z, 1.63))
    }

    @Test func aPointOnTheFrontIsHalfTheDepthOut() throws {
        var target = try artTarget()
        target.size.depth = 0.3
        let point = WallPieceFace(target: target).onFront(SIMD3(0.02, 1.7, 1.63))
        #expect(isClose(point.x, 0.17) && isClose(point.y, 1.7) && isClose(point.z, 1.63))
    }

    /// `bedroom-rect/good`'s `art-1`: 1.2 wide, 0.6 high, at (0.02, 2.13), yaw 90, elevation 1.3; no snaps.
    private func artTarget() throws -> PlacementTarget {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("bedroom-rect").validated()
        let layout = try catalog.layout(room: "bedroom-rect", variant: "good")
        let targets = PlacementTargets.make(layout: layout, room: room, snaps: [])
        return try #require(targets.first { $0.itemID == "art-1" })
    }
}
