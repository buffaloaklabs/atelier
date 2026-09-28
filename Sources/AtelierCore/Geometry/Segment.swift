import Foundation

/// A line segment on the floor plane, from `a` to `b`.
public struct Segment: Codable, Sendable, Hashable {
    public var a: Vec2
    public var b: Vec2

    public init(a: Vec2, b: Vec2) {
        self.a = a
        self.b = b
    }

    public var length: Double {
        a.distance(to: b)
    }

    /// The unit vector from `a` toward `b`, or `.zero` for a degenerate segment.
    public var direction: Vec2 {
        (b - a).normalized
    }

    public var midpoint: Vec2 {
        (a + b) * 0.5
    }

    /// The point `distance` meters from `a` along the segment's line (not clamped to the segment).
    public func point(at distance: Double) -> Vec2 {
        a + direction * distance
    }

    public func closestPoint(to point: Vec2) -> Vec2 {
        let span = b - a
        let lengthSquared = span.dot(span)
        guard lengthSquared > 0 else { return a }
        let fraction = min(max((point - a).dot(span) / lengthSquared, 0), 1)
        return a + span * fraction
    }

    public func distance(to point: Vec2) -> Double {
        closestPoint(to: point).distance(to: point)
    }

    /// Whether the two segments share at least one point. Touching at an endpoint counts.
    public func intersects(_ other: Segment) -> Bool {
        let d1 = orientation(other.a)
        let d2 = orientation(other.b)
        let d3 = other.orientation(a)
        let d4 = other.orientation(b)
        if d1 * d2 < 0 && d3 * d4 < 0 { return true }
        if d1 == 0 && boundsContain(other.a) { return true }
        if d2 == 0 && boundsContain(other.b) { return true }
        if d3 == 0 && other.boundsContain(a) { return true }
        if d4 == 0 && other.boundsContain(b) { return true }
        return false
    }

    /// Whether the two segments cross at a single point interior to both. Touching, sharing an endpoint and
    /// collinear overlap do not count.
    func properlyCrosses(_ other: Segment) -> Bool {
        let d1 = orientation(other.a)
        let d2 = orientation(other.b)
        let d3 = other.orientation(a)
        let d4 = other.orientation(b)
        return d1 * d2 < 0 && d3 * d4 < 0
    }

    public func distance(to other: Segment) -> Double {
        if intersects(other) { return 0 }
        return min(distance(to: other.a), distance(to: other.b), other.distance(to: a), other.distance(to: b))
    }

    /// The sign of the turn from this segment to `point`: −1, 0 or +1, with a small tolerance for collinearity.
    private func orientation(_ point: Vec2) -> Double {
        let value = (b - a).cross(point - a)
        let scale = max((b - a).length * (point - a).length, 1e-300)
        if abs(value) / scale < 1e-12 { return 0 }
        return value < 0 ? -1 : 1
    }

    private func boundsContain(_ point: Vec2) -> Bool {
        let epsilon = 1e-12
        return point.x >= min(a.x, b.x) - epsilon && point.x <= max(a.x, b.x) + epsilon
            && point.z >= min(a.z, b.z) - epsilon && point.z <= max(a.z, b.z) + epsilon
    }
}
