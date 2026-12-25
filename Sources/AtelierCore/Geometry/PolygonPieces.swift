import Foundation

extension Polygon {
    /// The part of this polygon inside `shape` that can be reached from `span`, a segment on the shape's edge, without
    /// leaving the shape: when a partition cuts `clipped(to:)` into pieces, those as near `span` as the nearest one, and
    /// otherwise `clipped(to:)` as it is.
    ///
    /// The floor in front of an opening is read this way, so what stands behind a thin wall is not in front of it
    /// (decision 1660).
    public func clipped(to shape: ConvexShape, reachedFrom span: Segment) -> Polygon {
        let whole = clipped(to: shape)
        return whole.part(reachedFrom: span, along: shape) ?? whole
    }

    /// Of this polygon, which `clipped(to:)` made with `shape`, the pieces as near `span` as the nearest one; `nil` when
    /// that is all of it.
    func part(reachedFrom span: Segment, along shape: ConvexShape) -> Polygon? {
        // Two pieces have three corners each.
        guard vertices.count >= 6 else { return nil }
        let pieces = pieces(along: shape)
        guard pieces.count > 1 else { return nil }
        let distances = pieces.map { piece in piece.edges.map { $0.distance(to: span) }.min() ?? .infinity }
        let nearest = distances.min() ?? 0
        let kept = zip(pieces, distances).filter { $0.1 <= nearest + 1e-6 }.map { $0.0 }
        guard kept.count < pieces.count else { return nil }
        // Several pieces come back as `clipped(to:)` gives them, joined by seams of no width.
        return Polygon(
            vertices: kept.count == 1 ? kept[0].vertices : kept.flatMap { $0.vertices + $0.vertices.prefix(1) })
    }

    /// The separate pieces of this polygon, which `clipped(to:)` made with `shape`: its edges without the seams that
    /// join the pieces, put together again. A seam lies along an edge of `shape` and is walked both ways, or walked
    /// against a piece's own edge there, so what is left of each such line is what is walked one way more than the
    /// other. Pieces of no area are left out. When the edges do not close into loops, the polygon comes back whole.
    func pieces(along shape: ConvexShape) -> [Polygon] {
        let tolerance = 1e-7
        let ring = signedArea > 0 ? Array(vertices.reversed()) : vertices
        let lines = shape.edges.filter { $0.length > tolerance }
        var onLine = [[Segment]](repeating: [], count: lines.count)
        var edges: [Segment] = []
        for edge in polygonEdges(ring) where edge.length > tolerance {
            let line = lines.firstIndex { line in
                [edge.a, edge.b].allSatisfy { abs(line.direction.cross($0 - line.a)) <= tolerance }
            }
            if let line { onLine[line].append(edge) } else { edges.append(edge) }
        }
        for (line, walked) in zip(lines, onLine) where !walked.isEmpty {
            func position(_ point: Vec2) -> Double { (point - line.a).dot(line.direction) }
            var stops: [Double] = []
            for stop in walked.flatMap({ [position($0.a), position($0.b)] }).sorted()
            where stops.last.map({ stop - $0 > tolerance }) ?? true {
                stops.append(stop)
            }
            for (from, to) in zip(stops, stops.dropFirst()) {
                let middle = (from + to) / 2
                let net: Int = walked.reduce(0) { sum, edge in
                    let (a, b) = (position(edge.a), position(edge.b))
                    guard min(a, b) < middle, middle < max(a, b) else { return sum }
                    return sum + (a < b ? 1 : -1)
                }
                guard net != 0 else { continue }
                let (start, end) = (line.point(at: from), line.point(at: to))
                edges.append(net > 0 ? Segment(a: start, b: end) : Segment(a: end, b: start))
            }
        }

        var pieces: [Polygon] = []
        while let first = edges.popLast() {
            var loop = [first]
            while let last = loop.last, last.b.distance(to: first.a) > 2 * tolerance {
                // Where pieces touch at a point, the sharpest turn toward the inside stays on the same piece.
                func turn(_ edge: Segment) -> Double {
                    let angle = atan2(last.direction.cross(edge.direction), last.direction.dot(edge.direction))
                    return angle < -.pi + 1e-6 ? .pi : angle
                }
                let following = edges.indices.filter { edges[$0].a.distance(to: last.b) <= 2 * tolerance }
                    .min { turn(edges[$0]) < turn(edges[$1]) }
                guard let next = following else { return [self] }
                loop.append(edges.remove(at: next))
            }
            let piece = Polygon(vertices: loop.map(\.a))
            if piece.area > 1e-9 { pieces.append(piece) }
        }
        return pieces
    }
}
