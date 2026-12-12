import Foundation

/// Where a point of a surface samples its image (decision 824): the image stretched over the whole surface, turned
/// clockwise in quarter turns first. No tiling, offset or crop.
enum SurfaceTexture {
    /// `(u, v)` is a point on the surface, (0, 0) its bottom left and (1, 1) its top right as the image should read;
    /// the result is where to sample the unturned image, with (0, 0) its bottom left, for the image turned
    /// `quarterTurns` clockwise. One turn gives `(1 - v, u)`.
    static func coordinate(u: Double, v: Double, quarterTurns: Int) -> (s: Double, t: Double) {
        var s = u
        var t = v
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) {
            (s, t) = (1 - t, s)
        }
        return (s, t)
    }
}
