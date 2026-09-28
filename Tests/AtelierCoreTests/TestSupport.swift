import AtelierCore
import Foundation

func isClose(_ a: Double, _ b: Double, within tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

func isClose(_ a: Vec2, _ b: Vec2, within tolerance: Double = 1e-9) -> Bool {
    a.distance(to: b) <= tolerance
}

/// The `living-l-shaped` fixture's outline: a 6.0 × 5.0 rectangle with a 2.5 × 2.0 notch cut from the corner at
/// `(6, 0)`, counterclockwise as seen from above.
let lShapedOutline = Polygon(vertices: [
    Vec2(x: 0, z: 0),
    Vec2(x: 0, z: 5),
    Vec2(x: 6, z: 5),
    Vec2(x: 6, z: 2),
    Vec2(x: 3.5, z: 2),
    Vec2(x: 3.5, z: 0),
])

func rectangle(width: Double, depth: Double) -> Polygon {
    Polygon(vertices: [
        Vec2(x: 0, z: 0),
        Vec2(x: 0, z: depth),
        Vec2(x: width, z: depth),
        Vec2(x: width, z: 0),
    ])
}
