import AtelierCore
import Foundation
import Testing
import simd

@testable import AtelierVisionKit

/// What the app reads from ARKit's matrices, turned into Core's terms (decision 528).
struct AnchorPoseTests {
    @Test func aMatrixGivesBackItsTransform() {
        for yaw in [0.0, 30, 90, 200, 359.5] {
            let transform = AlignmentTransform(yawDegrees: yaw, translation: Vec2(x: 1.25, z: -3.5))
            let (read, floor) = AnchorPose.transform(of: AnchorPose.matrix(transform, floorHeight: -1.4))
            #expect(abs(Angle.normalized(read.yawDegrees - yaw + 180) - 180) < 1e-9)
            #expect((read.translation - transform.translation).length < 1e-9)
            #expect(abs(floor + 1.4) < 1e-12)
        }
    }

    @Test func facingIsTheDevicesForwardOnTheFloor() throws {
        // A device turned 90° counterclockwise from above looks along -x, its -z turned.
        let device = AnchorPose.matrix(AlignmentTransform(yawDegrees: 90, translation: .zero), floorHeight: 1.6)
        let facing = try #require(AnchorPose.facing(device: device))
        #expect((facing - Vec2(x: -1, z: 0)).length < 1e-9)
        let straightDown = simd_double4x4(
            columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 0, -1, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 1.6, 0, 1)))
        #expect(AnchorPose.facing(device: straightDown) == nil)
    }

    @Test func aWallPlanesPointsLandOnTheFloor() throws {
        let anchor = AnchorPose.matrix(AlignmentTransform(yawDegrees: 0, translation: Vec2(x: 2, z: 0)), floorHeight: 0)
        let local: [SIMD3<Double>] = [[0, 0, 0], [0, 2.4, 0], [3, 0, 0], [3, 2.4, 0], [1.5, 1.2, 0]]
        let points = AnchorPose.floorPoints(local, originFromAnchor: anchor)
        #expect(points.first == Vec2(x: 2, z: 0))
        let wall = try #require(DetectedWall.fitted(toFloorPoints: points))
        #expect(abs(wall.segment.length - 3) < 1e-9)
    }

    @Test func adjustFromARememberedAnchorStartsWhereItIs() throws {
        var session = AlignmentSession()
        session.received(try visionFixtures.room("living-rect").validated(), rememberedAnchor: true)
        session.anchorTracked(true)
        #expect(session.phase == .anchored(.identity))
        let there = AlignmentTransform(yawDegrees: 12, translation: Vec2(x: 0.5, z: 1))
        session.adjust(from: there)
        #expect(session.phase == .confirming(there, cornerCheck: nil))
    }

    @Test func theHeadsetKeepsItsID() throws {
        let folder = try visionFolder()
        let first = HeadsetIdentity.advert(in: folder, name: "Made-up Vision Pro")
        let again = HeadsetIdentity.advert(in: folder, name: "Renamed Vision Pro")
        #expect(first.id == again.id)
        #expect(again.name == "Renamed Vision Pro")
    }
}
