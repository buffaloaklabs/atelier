import Foundation

/// The part of a shape standing in the band straight out from an item's edge, read for `seatSidesClear` and
/// `sofaBackToEntry`: how near the edge it comes and how much of the edge's length it runs along.
///
/// The band is the rectangle on `edge`, `depth` deep along `outward`. The shape is clipped to it; `gap` is how far out
/// from the edge's line the clipped part begins (0 when it reaches the edge or past it), and `low` and `high` bound the
/// clipped part along the edge, measured from `edge.a`. Clipping, not a sweep, so nothing about the reading steps as a
/// shape slides into the band past the edge's end: it enters running along none of the edge, which the rules read as
/// counting for nothing (`edgeOverlapRamp`).
struct EdgeBand: Sendable, Equatable {
    var gap: Double
    var low: Double
    var high: Double

    /// How much of the edge's length the clipped part runs along.
    var length: Double {
        max(0, high - low)
    }

    /// The reading of `polygon` in the band `depth` deep beyond `edge`, or `nil` when no part of it with area lies in
    /// the band.
    static func reading(of polygon: Polygon, beyond edge: Segment, outward: Vec2, depth: Double) -> EdgeBand? {
        guard depth > 1e-9, edge.length > 1e-9 else { return nil }
        let strip = ConvexShape(vertices: [edge.a, edge.b, edge.b + outward * depth, edge.a + outward * depth])
        let shared = polygon.clipped(to: strip)
        guard shared.vertices.count >= 3, shared.area > 1e-12 else { return nil }
        let along = (edge.b - edge.a).normalized
        let positions = shared.vertices.map { ($0 - edge.a).dot(along) }
        let distances = shared.vertices.map { ($0 - edge.a).dot(outward) }
        return EdgeBand(gap: max(0, distances.min() ?? 0), low: positions.min() ?? 0, high: positions.max() ?? 0)
    }

    /// How far a reading running along `length` of an edge counts: `length` over `ramp`, at most 1.
    static func share(_ length: Double, ramp: Double) -> Double {
        guard ramp > 1e-9 else { return length > 1e-9 ? 1 : 0 }
        return min(max(length / ramp, 0), 1)
    }
}
