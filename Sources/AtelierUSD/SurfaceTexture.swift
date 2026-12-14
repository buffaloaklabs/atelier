import AtelierCore
import Foundation

/// Where a point of a surface samples its image (decision 824): the image stretched over the whole surface, turned
/// clockwise in quarter turns first. No tiling, offset or crop.
enum SurfaceTexture {
    /// `WallFaces.coordinate`, which the headset shares (decision 840). One turn gives `(1 - v, u)`.
    static func coordinate(u: Double, v: Double, quarterTurns: Int) -> (s: Double, t: Double) {
        WallFaces.coordinate(u: u, v: v, quarterTurns: quarterTurns)
    }
}
