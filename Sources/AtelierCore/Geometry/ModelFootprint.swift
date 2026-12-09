import Foundation

/// A model's shape seen from above, enough to turn it (decision 423): the convex hull of its points in x–z, in meters,
/// and its lowest and highest y. A turn by `yawDegrees` is about +Y, as `Vec2.rotated(byDegrees:)` and USD's `rotateY`
/// turn, so a model's front at local +z faces +x after a turn of 90.
public struct ModelFootprint: Sendable, Equatable {
    public var hull: [Vec2]
    public var bottom: Double
    public var top: Double

    public init(hull: [Vec2], bottom: Double, top: Double) {
        self.hull = hull
        self.bottom = bottom
        self.top = top
    }

    /// The footprint of `points` (x and z) between `bottom` and `top`. The points are rounded to the micrometer and
    /// repeats dropped first: a mesh's points carried through a turn in single precision come out a few ulps apart
    /// along an edge, and the hull's test for a straight run, which allows 1e-12, then dropped a true corner.
    public init(points: [Vec2], bottom: Double, top: Double) {
        let rounded = Set(
            points.filter(\.isFinite).map { Vec2(x: ($0.x * 1e6).rounded() / 1e6, z: ($0.z * 1e6).rounded() / 1e6) })
        self.init(hull: ConvexShape.hull(of: Array(rounded)).vertices, bottom: bottom, top: top)
    }

    /// The x–z bounds of the hull turned by `yawDegrees`.
    public func bounds(turnedBy yawDegrees: Double) -> (min: Vec2, max: Vec2) {
        let turned = hull.map { $0.rotated(byDegrees: yawDegrees) }
        guard let first = turned.first else { return (.zero, .zero) }
        var low = first
        var high = first
        for point in turned.dropFirst() {
            low = Vec2(x: min(low.x, point.x), z: min(low.z, point.z))
            high = Vec2(x: max(high.x, point.x), z: max(high.z, point.z))
        }
        return (low, high)
    }

    /// Width, depth and height after a turn by `yawDegrees`.
    public func size(turnedBy yawDegrees: Double) -> ItemSize {
        let (low, high) = bounds(turnedBy: yawDegrees)
        return ItemSize(width: high.x - low.x, depth: high.z - low.z, height: top - bottom)
    }

    /// The step `squaredUp(near:)` searches in: half a degree.
    public static let squareUpStep = 0.5

    /// The turn nearest `yawDegrees` whose footprint box has the least area, so a model captured a few degrees off
    /// square lines up with its box; searched every `squareUpStep` degrees over one quarter turn, then shifted by
    /// whole quarter turns to lie within 45° of `yawDegrees`, so the side facing front does not change. In [0, 360).
    public func squaredUp(near yawDegrees: Double) -> Double {
        var best = 0.0
        var bestArea = Double.infinity
        var angle = 0.0
        while angle < 90 {
            let size = size(turnedBy: angle)
            let area = size.width * size.depth
            if area < bestArea - 1e-12 {
                bestArea = area
                best = angle
            }
            angle += ModelFootprint.squareUpStep
        }
        let quarters = ((yawDegrees - best) / 90).rounded()
        return Angle.normalized(best + quarters * 90)
    }

    /// The footprint box's area must shrink by more than this share for `startingTurn` to square a model up.
    public static let squareUpGain = 0.03

    /// The turn a model is first shown at: `squaredUp(near: 0)` when that shrinks the footprint box by more than
    /// `squareUpGain` against no turn, else 0, so a round or near-symmetric piece, whose least-area turn is noise,
    /// starts where it was captured.
    public func startingTurn() -> Double {
        let squared = squaredUp(near: 0)
        let plain = size(turnedBy: 0)
        let turned = size(turnedBy: squared)
        let plainArea = plain.width * plain.depth
        guard plainArea > 0, plainArea - turned.width * turned.depth > ModelFootprint.squareUpGain * plainArea else {
            return 0
        }
        return squared
    }
}
