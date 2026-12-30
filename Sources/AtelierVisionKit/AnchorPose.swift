import AtelierCore
import Foundation
import simd

/// Where the room's root sits in the world (decision 528).
public enum AnchorPose {
    /// World from room: a turn of `transform.yawDegrees` about +y, then (translation.x, floorHeight, translation.z).
    public static func matrix(_ transform: AlignmentTransform, floorHeight: Double) -> simd_double4x4 {
        let radians = transform.yawDegrees * .pi / 180
        let c = cos(radians)
        let s = sin(radians)
        // A turn counterclockwise from above about +y, which takes +z (0, 1) to +x (1, 0) at 90°, as
        // `Vec2.rotated(byDegrees:)` does: x' = x c + z s, z' = -x s + z c.
        return simd_double4x4(
            columns: (
                SIMD4(c, 0, -s, 0),
                SIMD4(0, 1, 0, 0),
                SIMD4(s, 0, c, 0),
                SIMD4(transform.translation.x, floorHeight, transform.translation.z, 1)
            ))
    }

    /// The transform and floor height a world-from-room matrix holds, the inverse of `matrix`: its yaw read from where
    /// it takes +z, its tilt ignored.
    public static func transform(of matrix: simd_double4x4) -> (transform: AlignmentTransform, floorHeight: Double) {
        let front = Vec2(x: matrix.columns.2.x, z: matrix.columns.2.z)
        // +z turned by the yaw is (sin, cos).
        let yaw = atan2(front.x, front.z) * 180 / .pi
        let origin = matrix.columns.3
        return (AlignmentTransform(yawDegrees: yaw, translation: Vec2(x: origin.x, z: origin.z)), origin.y)
    }

    /// Where someone wearing the headset faces on the floor, a unit vector, from the device's world transform (its
    /// forward is its -z); nil when they look straight up or down.
    public static func facing(device matrix: simd_double4x4) -> Vec2? {
        let forward = Vec2(x: -matrix.columns.2.x, z: -matrix.columns.2.z)
        let length = forward.length
        guard length > 1e-6 else { return nil }
        return forward * (1 / length)
    }

    /// Where the head of someone wearing the headset is and faces, from the device's world transform; nil when `facing`
    /// is.
    public static func head(device matrix: simd_double4x4) -> HeadPose? {
        guard let facing = facing(device: matrix) else { return nil }
        let place = matrix.columns.3
        return HeadPose(position: SIMD3(place.x, place.y, place.z), facing: facing)
    }

    /// The points of a mesh in its anchor's space, put in the world through `originFromAnchor` and dropped onto the
    /// floor as (x, z): what `DetectedWall.fitted(toFloorPoints:)` reads for a wall plane.
    public static func floorPoints(_ local: [SIMD3<Double>], originFromAnchor: simd_double4x4) -> [Vec2] {
        local.map { point in
            let world = originFromAnchor * SIMD4(point.x, point.y, point.z, 1)
            return Vec2(x: world.x, z: world.z)
        }
    }
}
