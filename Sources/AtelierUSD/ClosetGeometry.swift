import AtelierCore
import Foundation

/// A room's closets as the exported stage draws them (decision 1437): how deep the room's walls are in front of each,
/// and each closet's own walls.
///
/// No drawn wall enters a closet or the room. Where another closet is nearer than a wall's thickness, the wall is cut or
/// thinned to what lies between; a closet's wall and a room's wall beside each other take half of the gap each, since
/// they may be in different colors and one's outer face would otherwise lie on the other's inner one. A wall is never
/// thinner than `minimumDepth`, so two spaces closer than that, which validation's tolerance allows, still have one.
enum ClosetGeometry {
    /// A stretch of a room's wall drawn to a depth of its own: in front of a closet's face, to the face, and beside a
    /// closet that leaves less than the wall's thickness, to what lies between. Meters along the wall, and how deep the
    /// wall is drawn at each end. Both depths are 0 where a wall's run past its corner would enter a closet, and nothing
    /// is drawn.
    struct Thickening: Equatable, Sendable {
        var start: Double
        var end: Double
        var startDepth: Double
        var endDepth: Double

        func depth(at along: Double) -> Double {
            startDepth + (endDepth - startDepth) * (along - start) / (end - start)
        }
    }

    /// 1 cm: the least a wall is drawn deep.
    static let minimumDepth = 0.01

    /// Every stretch of wall `index` that is not simply `thickness` deep, or that stands in front of a face of one of
    /// the room's closets, in order along the wall. None in a room without closets.
    ///
    /// A face is an edge a doorway is on. In front of one, from `thickness` before its start to `thickness` past its end
    /// but within the wall, the wall is as deep as the face is far, read at each end, so a skewed face is met along its
    /// whole length. Where two closets' stretches meet, the depth before a face is that face's own.
    static func thickenings(ofWall index: Int, in room: Room, thickness: Double) -> [Thickening] {
        guard let closets = room.closets, !closets.isEmpty else { return [] }
        let wall = room.walls[index]
        let length = wall.length
        guard length > 1e-9 else { return [] }
        let faces = closets.flatMap { faces(of: $0, in: room) }.filter { $0.wall == index }
        let past = ShellGeometry.cornerExtensions(ofWall: index, in: room, thickness: thickness)
        let base = Base(origin: wall.start, direction: wall.segment.direction, outward: -wall.inwardNormal)
        let everyCloset = closets.map { Obstacle(edges: $0.polygon.edges, polygon: $0.polygon, share: 1) }
        let everyClosetHalved = closets.map { Obstacle(edges: $0.polygon.edges, polygon: $0.polygon, share: 0.5) }
        var otherWalls = room.outlinePolygon.edges
        otherWalls.remove(at: index)
        let theRoom = Obstacle(edges: otherWalls, polygon: room.outlinePolygon, share: 0.5)

        let ends = faces.flatMap {
            [$0.span.start - thickness, $0.span.start, $0.span.end, $0.span.end + thickness]
        }
        var result: [Thickening] = []
        for (start, end) in intervals(from: -past.start, to: length + past.end, cuts: [0, length] + ends) {
            let middle = (start + end) / 2
            let isOnWall = middle > 0 && middle < length
            func faceSpan() -> Thickening? {
                guard isOnWall else { return nil }
                let spans = faces.map(\.span)
                let nearest = spans.filter { $0.start < middle && middle < $0.end }
                    .min { $0.depth(at: middle) < $1.depth(at: middle) }
                return nearest
                    ?? spans.filter { $0.start - thickness < middle && middle < $0.end + thickness }
                    .max { $0.depth(at: middle) < $1.depth(at: middle) }
            }
            let face = faceSpan()
            let stretches = clearStretches(
                of: base, from: start, to: end, target: face.map(Line.init) ?? Line(at0: thickness, slope: 0),
                obstacles: face == nil ? everyClosetHalved : everyCloset + [theRoom], isRunPastCorner: !isOnWall)
            result += stretches.filter {
                face != nil || $0.startDepth != thickness || $0.endDepth != thickness
            }
        }
        return merged(result)
    }

    /// The closet's own wall boxes, by edge number (1-based, the normalized outline's order): none for a stretch of a
    /// face the room's wall stands in front of. Each is up to `thickness` deep outside its edge and as high as the
    /// closet's ceiling, its corners closed as the room's are. A side that meets a face runs on toward the room only
    /// where the room's wall ends beside it, and then halfway into that wall's band, never to its inside.
    ///
    /// A closet whose doorways cannot be read has no face, and so a box at every edge.
    static func wallPieces(of closet: Closet, in room: Room, thickness: Double) -> [(edge: Int, pieces: [Prism])] {
        let polygon = closet.polygon.normalized()
        let edges = polygon.edges
        let faces = faces(of: closet, in: room)
        // The stretches of each edge no wall of the room stands in front of, in meters along the edge.
        let bare = edges.indices.map { index in
            uncovered(edges[index], by: faces.filter { $0.edge == index }.map { room.walls[$0.wall] })
        }
        let others = (room.closets ?? []).filter { $0.id != closet.id }.map {
            Obstacle(edges: $0.polygon.edges, polygon: $0.polygon, share: 1)
        }
        let theRoom = Obstacle(edges: room.outlinePolygon.edges, polygon: room.outlinePolygon, share: 0.5)

        /// How far the box of an edge runs on past the corner it shares with edge `neighbor`.
        func reach(past corner: Vec2, incoming: Segment, outgoing: Segment, neighbor: Int) -> Double {
            let closing = ShellGeometry.cornerExtension(
                incoming: incoming.direction, outgoing: outgoing.direction, thickness: thickness)
            guard closing > 0 else { return 0 }
            let isBare = bare[neighbor].contains { stretch in
                [stretch.start, stretch.end].contains { along in
                    (edges[neighbor].a + edges[neighbor].direction * along).distance(to: corner) < 1e-6
                }
            }
            guard !isBare else { return closing }
            for face in faces where face.edge == neighbor {
                let wall = room.walls[face.wall]
                let along = (corner - wall.start).dot(wall.segment.direction)
                guard along > -1e-6, along < wall.length + 1e-6 else { continue }
                let left = along > (face.span.start + face.span.end) / 2 ? wall.length - along : along
                guard left < thickness - 1e-9 else { return 0 }
                return max(0, -(corner - wall.start).dot(wall.inwardNormal) - thickness / 2)
            }
            return 0
        }

        var result: [(edge: Int, pieces: [Prism])] = []
        for (index, edge) in edges.enumerated() {
            let direction = edge.direction
            // The outline runs counterclockwise from above, so its inside is to the direction's (z, −x) side.
            let base = Base(
                origin: edge.a, direction: direction, outward: Vec2(x: -direction.z, z: direction.x))
            var ownEdges = edges
            ownEdges.remove(at: index)
            let obstacles = others + [theRoom, Obstacle(edges: ownEdges, polygon: polygon, share: 1)]
            let previous = (index + edges.count - 1) % edges.count
            let next = (index + 1) % edges.count
            var pieces: [Prism] = []
            for stretch in bare[index] {
                var spans = [(start: stretch.start, end: stretch.end, isRunPastCorner: false)]
                if stretch.start <= 1e-6 {
                    let reach = reach(past: edge.a, incoming: edges[previous], outgoing: edge, neighbor: previous)
                    spans.insert((-reach, stretch.start, true), at: 0)
                }
                if stretch.end >= edge.length - 1e-6 {
                    let reach = reach(past: edge.b, incoming: edge, outgoing: edges[next], neighbor: next)
                    spans.append((stretch.end, edge.length + reach, true))
                }
                let drawn = spans.filter { $0.end - $0.start > 1e-9 }.flatMap { span in
                    clearStretches(
                        of: base, from: span.start, to: span.end, target: Line(at0: thickness, slope: 0),
                        obstacles: obstacles, isRunPastCorner: span.isRunPastCorner)
                }
                for piece in merged(drawn) where max(piece.startDepth, piece.endDepth) > 0 {
                    pieces.append(base.prism(piece, bottom: 0, top: closet.ceilingHeight))
                }
            }
            if !pieces.isEmpty { result.append((index + 1, pieces)) }
        }
        return result
    }

    /// The floor through each of the closet's doorways, from the room's wall line to the closet's face, by the doorway's
    /// number (1-based, the closet's `openingIDs` order). None for a doorway with no gap or with a sill above the floor,
    /// and none when the doorways cannot be read.
    static func thresholds(of closet: Closet, in room: Room) -> [(doorway: Int, outline: [Vec2])] {
        let edges = closet.polygon.normalized().edges
        return (closet.doorways(in: room) ?? []).enumerated().compactMap { index, doorway in
            guard let opening = room.opening(doorway.openingID), opening.sillHeight <= 1e-6,
                let wall = room.wall(opening.wallID)
            else { return nil }
            let edge = edges[doorway.edge]
            let onFace = [doorway.end, doorway.start].map { edge.a + edge.direction * $0 }
            // A face touching the wall line, or before it by the tolerance validation allows, leaves no floor to draw.
            let gaps = onFace.map { ($0 - wall.start).dot(-wall.inwardNormal) }
            guard gaps.allSatisfy({ $0 > 1e-6 }) else { return nil }
            return (index + 1, [doorway.wallStart, doorway.wallEnd] + onFace)
        }
    }

    // MARK: Faces

    /// One face of a closet as its door's wall sees it: the closet's edge, the wall's index, and the face's span along
    /// the wall's line, which may run past the wall's ends, with how far behind the wall it lies at each end.
    private struct Face {
        var edge: Int
        var wall: Int
        var span: Thickening
    }

    /// The closet's faces, one per edge and wall; none when its doorways cannot be read.
    private static func faces(of closet: Closet, in room: Room) -> [Face] {
        let edges = closet.polygon.normalized().edges
        var faces: [Face] = []
        for doorway in closet.doorways(in: room) ?? [] {
            guard let wallID = room.opening(doorway.openingID)?.wallID,
                let index = room.walls.firstIndex(where: { $0.id == wallID }),
                !faces.contains(where: { $0.edge == doorway.edge && $0.wall == index })
            else { continue }
            let wall = room.walls[index]
            let ends = [edges[doorway.edge].a, edges[doorway.edge].b]
                .map { point in
                    (
                        along: (point - wall.start).dot(wall.segment.direction),
                        depth: -(point - wall.start).dot(wall.inwardNormal)
                    )
                }
                .sorted { $0.along < $1.along }
            faces.append(
                Face(
                    edge: doorway.edge, wall: index,
                    span: Thickening(
                        start: ends[0].along, end: ends[1].along, startDepth: ends[0].depth, endDepth: ends[1].depth)))
        }
        return faces
    }

    /// The stretches of `edge`, in meters along it, that lie straight out from none of `walls`.
    private static func uncovered(_ edge: Segment, by walls: [Wall]) -> [(start: Double, end: Double)] {
        var bare = [(start: 0.0, end: edge.length)]
        for wall in walls {
            let direction = wall.segment.direction
            let first = (edge.a - wall.start).dot(direction)
            let rate = edge.direction.dot(direction)
            let ends = [(0 - first) / rate, (wall.length - first) / rate].sorted()
            bare = bare.flatMap { stretch in
                [(stretch.start, min(stretch.end, ends[0])), (max(stretch.start, ends[1]), stretch.end)]
            }
        }
        return bare.filter { $0.end - $0.start > 1e-6 }
    }

    // MARK: What lies between

    /// The line a wall is drawn outside of.
    private struct Base {
        var origin: Vec2
        var direction: Vec2
        var outward: Vec2

        func along(_ point: Vec2) -> Double { (point - origin).dot(direction) }
        func depth(_ point: Vec2) -> Double { (point - origin).dot(outward) }

        func prism(_ stretch: Thickening, bottom: Double, top: Double) -> Prism {
            let a = origin + direction * stretch.start
            let b = origin + direction * stretch.end
            return Prism(
                base: [a, b, b + outward * stretch.endDepth, a + outward * stretch.startDepth], bottom: bottom, top: top
            )
        }
    }

    /// A space no wall may enter: its outline and how much of the gap before it a wall may take.
    private struct Obstacle {
        var edges: [Segment]
        var polygon: Polygon
        var share: Double
    }

    /// A depth that changes evenly along a base.
    private struct Line {
        var at0: Double
        var slope: Double

        init(at0: Double, slope: Double) {
            self.at0 = at0
            self.slope = slope
        }

        init(_ span: Thickening) {
            slope = (span.endDepth - span.startDepth) / (span.end - span.start)
            at0 = span.startDepth - slope * span.start
        }

        func callAsFunction(_ along: Double) -> Double { at0 + slope * along }

        /// Where the two meet, unless they run side by side.
        func crossing(_ other: Line) -> Double? {
            abs(slope - other.slope) > 1e-12 ? (other.at0 - at0) / (slope - other.slope) : nil
        }
    }

    /// `base` from `start` to `end`, split so the depth changes evenly in each stretch: `target`, or less where an
    /// obstacle is nearer. A depth under `minimumDepth` becomes `minimumDepth`, or 0 on a run past a corner, which only
    /// closes the corner and is left out where there is no room for it.
    private static func clearStretches(
        of base: Base, from start: Double, to end: Double, target: Line, obstacles: [Obstacle], isRunPastCorner: Bool
    ) -> [Thickening] {
        // Between two cuts no outline starts, ends or crosses the base, so one edge is the nearest or two cross once.
        var cuts: [Double] = []
        var limits: [(from: Double, to: Double, line: Line)] = []
        for obstacle in obstacles {
            for edge in obstacle.edges {
                let (first, second) = (base.along(edge.a), base.along(edge.b))
                cuts += [first, second]
                guard abs(second - first) > 1e-9 else { continue }
                let (firstDepth, secondDepth) = (base.depth(edge.a), base.depth(edge.b))
                let slope = (secondDepth - firstDepth) / (second - first)
                let line = Line(at0: firstDepth - slope * first, slope: slope)
                if let zero = line.crossing(Line(at0: 0, slope: 0)) { cuts.append(zero) }
                limits.append(
                    (
                        min(first, second), max(first, second),
                        Line(at0: line.at0 * obstacle.share, slope: line.slope * obstacle.share)
                    ))
            }
        }
        let least = Line(at0: minimumDepth, slope: 0)
        let tooThin = isRunPastCorner ? 0 : minimumDepth
        var result: [Thickening] = []
        for (from, to) in intervals(from: start, to: end, cuts: cuts) {
            let middle = (from + to) / 2
            let point = base.origin + base.direction * middle
            if obstacles.contains(where: {
                $0.polygon.contains(point) && $0.polygon.distanceToBoundary(from: point) > 1e-6
            }) {
                result.append(Thickening(start: from, end: to, startDepth: tooThin, endDepth: tooThin))
                continue
            }
            let lines =
                [target]
                + limits.filter { $0.from < middle && middle < $0.to && $0.line(middle) > -1e-6 }.map(\.line)
            var crossings = lines.compactMap { $0.crossing(least) }
            for (position, line) in lines.enumerated() {
                crossings += lines[(position + 1)...].compactMap { line.crossing($0) }
            }
            for (start, end) in intervals(from: from, to: to, cuts: crossings) {
                let middle = (start + end) / 2
                let nearest = lines.min { $0(middle) < $1(middle) } ?? target
                let isTooThin = nearest(middle) < minimumDepth
                result.append(
                    Thickening(
                        start: start, end: end, startDepth: isTooThin ? tooThin : nearest(start),
                        endDepth: isTooThin ? tooThin : nearest(end)))
            }
        }
        return result
    }

    /// The stretches between `start`, `end` and the cuts between them, in order; cuts closer than 1e-7 m are one.
    private static func intervals(from start: Double, to end: Double, cuts: [Double]) -> [(Double, Double)] {
        guard end > start else { return [] }
        var points = [start]
        for cut in cuts.sorted() where cut - (points.last ?? start) > 1e-7 && end - cut > 1e-7 {
            points.append(cut)
        }
        points.append(end)
        return Array(zip(points, points.dropFirst()))
    }

    /// The stretches with neighbors that run on in one line joined.
    private static func merged(_ stretches: [Thickening]) -> [Thickening] {
        var result: [Thickening] = []
        for stretch in stretches {
            if let last = result.last, abs(last.end - stretch.start) < 1e-9,
                abs(last.endDepth - stretch.startDepth) < 1e-9,
                abs(Line(last).slope - Line(stretch).slope) < 1e-7
            {
                result[result.count - 1].end = stretch.end
                result[result.count - 1].endDepth = stretch.endDepth
            } else {
                result.append(stretch)
            }
        }
        return result
    }
}
