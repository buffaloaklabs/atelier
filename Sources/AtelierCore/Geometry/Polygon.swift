import Foundation

/// A closed polygon on the floor plane, possibly non-convex, such as a room outline.
///
/// The closing edge from the last vertex back to the first is implicit. "Counterclockwise as seen from above" means a
/// negative `signedArea`, because +z points down the page.
public struct Polygon: Codable, Sendable, Hashable {
    public var vertices: [Vec2]

    public init(vertices: [Vec2]) {
        self.vertices = vertices
    }

    /// The shoelace area over (x, z): negative when the vertices run counterclockwise as seen from above.
    public var signedArea: Double {
        shoelaceSum(vertices) / 2
    }

    public var area: Double {
        abs(signedArea)
    }

    public var centroid: Vec2 {
        polygonCentroid(vertices)
    }

    public var isCounterclockwiseFromAbove: Bool {
        signedArea < 0
    }

    public var edges: [Segment] {
        polygonEdges(vertices)
    }

    public var boundingBox: BoundingBox {
        BoundingBox(enclosing: vertices)
    }

    /// This polygon with repeated vertices (including a repeated closing vertex) and collinear vertices removed, and
    /// its order reversed if needed so it runs counterclockwise as seen from above. Reversal keeps the first vertex
    /// first.
    public func normalized(collinearTolerance: Double = 1e-6) -> Polygon {
        var points: [Vec2] = []
        for vertex in vertices where points.last.map({ $0.distance(to: vertex) > collinearTolerance }) ?? true {
            points.append(vertex)
        }
        while points.count > 1, let first = points.first, let last = points.last,
            first.distance(to: last) <= collinearTolerance
        {
            points.removeLast()
        }

        var changed = true
        while changed && points.count >= 3 {
            changed = false
            for index in points.indices {
                let previous = points[(index + points.count - 1) % points.count]
                let next = points[(index + 1) % points.count]
                if Segment(a: previous, b: next).distance(to: points[index]) <= collinearTolerance {
                    points.remove(at: index)
                    changed = true
                    break
                }
            }
        }

        if shoelaceSum(points) > 0, let first = points.first {
            points = [first] + points.dropFirst().reversed()
        }
        return Polygon(vertices: points)
    }

    /// Whether the polygon has at least three vertices, a nonzero area, and edges that meet only at shared vertices.
    public var isSimple: Bool {
        guard vertices.count >= 3, area > 1e-12 else { return false }
        let edges = self.edges
        let count = edges.count
        for first in 0..<count {
            for second in (first + 1)..<count {
                let adjacent = second == first + 1 || (first == 0 && second == count - 1)
                if adjacent {
                    // Adjacent edges share one vertex; they must not fold back over each other.
                    let shared = second == first + 1 ? edges[first].b : edges[first].a
                    let firstOther = shared == edges[first].a ? edges[first].b : edges[first].a
                    let secondOther = shared == edges[second].a ? edges[second].b : edges[second].a
                    let turn = (firstOther - shared).cross(secondOther - shared)
                    let sameDirection = (firstOther - shared).dot(secondOther - shared) > 0
                    if abs(turn) < 1e-12 && sameDirection { return false }
                } else if edges[first].intersects(edges[second]) {
                    return false
                }
            }
        }
        return true
    }

    /// Whether `point` is inside the polygon or within 1e-9 m of its boundary.
    public func contains(_ point: Vec2) -> Bool {
        if distanceToBoundary(from: point) <= 1e-9 { return true }
        var inside = false
        let count = vertices.count
        guard count >= 2 else { return false }
        for index in 0..<count {
            let a = vertices[index]
            let b = vertices[(index + 1) % count]
            if (a.z > point.z) != (b.z > point.z) {
                let crossingX = a.x + (point.z - a.z) / (b.z - a.z) * (b.x - a.x)
                if point.x < crossingX { inside.toggle() }
            }
        }
        return inside
    }

    /// Whether `shape` lies inside the polygon, allowing it to poke through the boundary by up to `tolerance` meters.
    ///
    /// The tolerance is Euclidean: every vertex of the shape must be inside the polygon or within `tolerance` of its
    /// boundary, so a corner pushed into a corner of the room is measured by its true distance, not per wall. Works for
    /// non-convex polygons: the shape, shrunk inward by `tolerance`, must also have every vertex inside, no polygon
    /// edge crossing its edges, and no polygon vertex strictly inside it, which catches a shape spanning a notch. A
    /// shape too small to shrink is judged by its vertices and centroid.
    public func contains(_ shape: ConvexShape, tolerance: Double) -> Bool {
        let verticesClose = shape.vertices.allSatisfy { contains($0) || distanceToBoundary(from: $0) <= tolerance }
        guard verticesClose else { return false }
        guard let core = shape.shrunk(by: tolerance) else {
            return contains(shape.centroid)
        }
        let edgeMidpoints = core.edges.map(\.midpoint)
        guard (core.vertices + edgeMidpoints + [core.centroid]).allSatisfy(contains) else { return false }
        let boundary = edges
        for coreEdge in core.edges where boundary.contains(where: { $0.properlyCrosses(coreEdge) }) {
            return false
        }
        return !vertices.contains { vertex in
            core.contains(vertex) && !core.edges.contains { $0.distance(to: vertex) <= 1e-9 }
        }
    }

    public func distanceToBoundary(from point: Vec2) -> Double {
        let count = vertices.count
        guard count >= 2 else { return .infinity }
        var nearest = Double.infinity
        for index in 0..<count {
            nearest = min(nearest, Segment(a: vertices[index], b: vertices[(index + 1) % count]).distance(to: point))
        }
        return nearest
    }

    /// The part of this polygon inside the convex `shape` (Sutherland–Hodgman). The polygon may be non-convex; when the
    /// part falls apart into pieces, they come back joined by zero-width seams along the shape's edges, which leaves
    /// the area and the covered points right. An empty polygon means nothing is inside.
    public func clipped(to shape: ConvexShape) -> Polygon {
        clipped(toConvex: shape.vertices)
    }

    /// `clipped(to:)` for the vertices of a convex polygon in either winding.
    func clipped(toConvex clip: [Vec2]) -> Polygon {
        // The inside test below assumes counterclockwise from above.
        let clip = shoelaceSum(clip) > 0 ? Array(clip.reversed()) : clip
        var output = vertices
        for edge in polygonEdges(clip) where edge.length > 1e-12 {
            let input = output
            output = []
            guard let last = input.last else { break }
            // Counterclockwise from above, a point is inside an edge when the cross product is not positive.
            func isInside(_ point: Vec2) -> Bool {
                (edge.b - edge.a).cross(point - edge.a) <= 1e-12
            }
            func crossing(_ from: Vec2, _ to: Vec2) -> Vec2 {
                let direction = edge.b - edge.a
                let fromSide = direction.cross(from - edge.a)
                let toSide = direction.cross(to - edge.a)
                return from + (to - from) * (fromSide / (fromSide - toSide))
            }
            var previous = last
            for current in input {
                if isInside(current) {
                    if !isInside(previous) { output.append(crossing(previous, current)) }
                    output.append(current)
                } else if isInside(previous) {
                    output.append(crossing(previous, current))
                }
                previous = current
            }
        }
        return Polygon(vertices: output)
    }

    /// Whether the polygon and `shape` share some area. Shapes that only touch the boundary do not overlap.
    public func overlaps(_ shape: ConvexShape) -> Bool {
        clipped(to: shape).area > 1e-9
    }
}

extension ConvexShape {
    /// The shape with every edge moved inward by `distance`, or `nil` when that leaves nothing.
    func shrunk(by distance: Double) -> ConvexShape? {
        guard distance > 0 else { return self }
        let edges = self.edges.filter { $0.length > 1e-12 }
        guard edges.count >= 3 else { return nil }
        // Counterclockwise from above, the interior is on the side where `direction.cross(point - a)` is negative,
        // so the inward normal is the direction rotated to (z, −x).
        let offsetEdges = edges.map { edge -> (point: Vec2, direction: Vec2) in
            let direction = edge.direction
            let inward = Vec2(x: direction.z, z: -direction.x)
            return (edge.a + inward * distance, direction)
        }
        var result: [Vec2] = []
        for index in offsetEdges.indices {
            let previous = offsetEdges[(index + offsetEdges.count - 1) % offsetEdges.count]
            let current = offsetEdges[index]
            let denominator = previous.direction.cross(current.direction)
            if abs(denominator) < 1e-12 {
                // Parallel neighbors (a collinear vertex): the offset point on the current edge's line will do.
                result.append(current.point)
                continue
            }
            let t = (current.point - previous.point).cross(current.direction) / denominator
            result.append(previous.point + previous.direction * t)
        }
        let shrunk = ConvexShape(vertices: result)
        // Over-shrinking turns the polygon inside out, which flips the sign of its shoelace sum.
        guard shoelaceSum(result) < -1e-15, shrunk.area < area else { return nil }
        return shrunk
    }
}
