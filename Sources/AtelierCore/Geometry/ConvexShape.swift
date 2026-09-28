import Foundation

/// A convex polygon on the floor plane, stored counterclockwise as seen from above.
///
/// The initializer reverses clockwise input, so `vertices` is always counterclockwise from above (a negative shoelace
/// sum over (x, z)).
public struct ConvexShape: Codable, Sendable, Hashable {
    public private(set) var vertices: [Vec2]

    public init(vertices: [Vec2]) {
        self.vertices = shoelaceSum(vertices) > 0 ? Array(vertices.reversed()) : vertices
    }

    private enum CodingKeys: String, CodingKey {
        case vertices
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(vertices: try container.decode([Vec2].self, forKey: .vertices))
    }

    public var edges: [Segment] {
        polygonEdges(vertices)
    }

    public var area: Double {
        abs(shoelaceSum(vertices)) / 2
    }

    public var centroid: Vec2 {
        polygonCentroid(vertices)
    }

    public var boundingBox: BoundingBox {
        BoundingBox(enclosing: vertices)
    }

    /// Whether `point` is inside the shape or on its boundary.
    public func contains(_ point: Vec2) -> Bool {
        guard vertices.count >= 3 else { return false }
        return edges.allSatisfy { edge in
            (edge.b - edge.a).cross(point - edge.a) <= 1e-12 * max(edge.length, 1)
        }
    }

    /// Whether the interiors intersect by more than `tolerance` meters along every separating-axis candidate. Shapes
    /// that only touch do not overlap.
    public func overlaps(_ other: ConvexShape, tolerance: Double = 0) -> Bool {
        guard vertices.count >= 3, other.vertices.count >= 3 else { return false }
        for axis in separatingAxes(with: other) {
            let mine = project(onto: axis)
            let theirs = other.project(onto: axis)
            let overlap = min(mine.upperBound, theirs.upperBound) - max(mine.lowerBound, theirs.lowerBound)
            if overlap <= tolerance + 1e-9 { return false }
        }
        return true
    }

    /// The shortest gap between the two shapes, or 0 when they touch or overlap.
    public func distance(to other: ConvexShape) -> Double {
        if overlaps(other) { return 0 }
        let fromMine = vertices.flatMap { vertex in other.edges.map { $0.distance(to: vertex) } }
        let fromTheirs = other.vertices.flatMap { vertex in edges.map { $0.distance(to: vertex) } }
        return (fromMine + fromTheirs).min() ?? .infinity
    }

    /// The shortest translation that moves this shape out of `other`, or `nil` when they do not overlap. After the
    /// translation the two shapes touch.
    public func minimumTranslation(awayFrom other: ConvexShape) -> Vec2? {
        guard overlaps(other) else { return nil }
        var best: Vec2?
        var bestLength = Double.infinity
        for axis in separatingAxes(with: other) {
            let mine = project(onto: axis)
            let theirs = other.project(onto: axis)
            let forward = theirs.upperBound - mine.lowerBound
            let backward = mine.upperBound - theirs.lowerBound
            if forward < bestLength {
                bestLength = forward
                best = axis * forward
            }
            if backward < bestLength {
                bestLength = backward
                best = axis * -backward
            }
        }
        return best
    }

    private func separatingAxes(with other: ConvexShape) -> [Vec2] {
        (edges + other.edges).compactMap { edge in
            let direction = edge.direction
            return direction == .zero ? nil : Vec2(x: -direction.z, z: direction.x)
        }
    }

    private func project(onto axis: Vec2) -> ClosedRange<Double> {
        let values = vertices.map { $0.dot(axis) }
        return values.min()!...values.max()!
    }
}

/// Twice the signed area of a closed polygon: Σ `v[i].cross(v[i + 1])`. Negative when the vertices run
/// counterclockwise as seen from above.
func shoelaceSum(_ vertices: [Vec2]) -> Double {
    guard vertices.count >= 3 else { return 0 }
    var sum = 0.0
    for index in vertices.indices {
        sum += vertices[index].cross(vertices[(index + 1) % vertices.count])
    }
    return sum
}

func polygonEdges(_ vertices: [Vec2]) -> [Segment] {
    guard vertices.count >= 2 else { return [] }
    return vertices.indices.map { Segment(a: vertices[$0], b: vertices[($0 + 1) % vertices.count]) }
}

func polygonCentroid(_ vertices: [Vec2]) -> Vec2 {
    let twiceArea = shoelaceSum(vertices)
    guard abs(twiceArea) > 1e-15 else {
        guard !vertices.isEmpty else { return .zero }
        return vertices.reduce(.zero, +) * (1 / Double(vertices.count))
    }
    var x = 0.0
    var z = 0.0
    for index in vertices.indices {
        let current = vertices[index]
        let next = vertices[(index + 1) % vertices.count]
        let cross = current.cross(next)
        x += (current.x + next.x) * cross
        z += (current.z + next.z) * cross
    }
    return Vec2(x: x / (3 * twiceArea), z: z / (3 * twiceArea))
}
