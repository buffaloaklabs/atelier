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
}
