import Foundation

/// The unit direction of greatest spread of `points` about `mean` (the principal axis).
func principalDirection(_ points: [Vec2], mean: Vec2) -> Vec2 {
    var xx = 0.0
    var xz = 0.0
    var zz = 0.0
    for point in points {
        let d = point - mean
        xx += d.x * d.x
        xz += d.x * d.z
        zz += d.z * d.z
    }
    let angle = 0.5 * atan2(2 * xz, xx - zz)
    return Vec2(x: cos(angle), z: sin(angle))
}
