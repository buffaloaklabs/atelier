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
    /// the room's closets, in order along the wall. In a room without closets, only those where another wall of the
    /// room, such as a thin partition's other side, is nearer than twice `thickness` behind it: each wall takes half of
    /// what lies between, so neither comes out through the other's face (decision 1602).
    ///
    /// A face is an edge a doorway is on. In front of one, from `thickness` before its start to `thickness` past its end
    /// but within the wall, the wall is as deep as the face is far, read at each end, so a skewed face is met along its
    /// whole length. Where two closets' stretches meet, the depth before a face is that face's own, and between two faces
    /// the shallower one's; the closets' own side walls close the rest. A closet whose doorways cannot be read changes no
    /// wall.
    static func thickenings(ofWall index: Int, in room: Room, thickness: Double) -> [Thickening] {
        let closets = (room.closets ?? []).filter { $0.doorways(in: room) != nil }
        let wall = room.walls[index]
        let length = wall.length
        guard length > 1e-9 else { return [] }
        let faces = closets.flatMap { faces(of: $0, in: room) }.filter { $0.wall == index }
        let past = ShellGeometry.cornerExtensions(ofWall: index, in: room, thickness: thickness)
        let base = Base(origin: wall.start, direction: wall.segment.direction, outward: -wall.inwardNormal)
        let everyCloset = closets.map { Obstacle(edges: $0.polygon.edges, polygon: $0.polygon, share: 1) }
        var otherWalls = room.outlinePolygon.edges
        otherWalls.remove(at: index)
        // Away from a face, half the gap to a closet, to the wall before a face of one on another wall, or to a wall of
        // the room.
        let beside =
            (closets.map(\.polygon) + closets.flatMap { stretchesBeforeFaces(of: $0, in: room) })
            .map { Obstacle(edges: $0.edges, polygon: $0, share: 0.5) }
            + [Obstacle(edges: otherWalls, polygon: room.outlinePolygon, share: 0.5)]
        // Before a face, a wall of the room farther off than the face leaves the depth to the face.
        // `aWallBeyondTheClosetDoesNotThinTheOneBeforeIt` fails without `limitsOnlyWithinTarget`.
        let theRoom = Obstacle(
            edges: otherWalls, polygon: room.outlinePolygon, share: 0.5, limitsOnlyWithinTarget: true)

        // How far the wall runs on past its corners before a closet or another arm of the room there.
        let spaces = closets.map(\.polygon) + [room.outlinePolygon]
        let before = base.run(past: 0, by: -past.start, outOf: spaces)
        let after = base.run(past: length, by: past.end, outOf: spaces)
        let ends = faces.flatMap {
            [$0.span.start - thickness, $0.span.start, $0.span.end, $0.span.end + thickness]
        }
        var result: [Thickening] = []
        for (start, end) in intervals(from: before, to: length + after, cuts: [0, length] + ends) {
            let middle = (start + end) / 2
            let isOnWall = middle > 0 && middle < length
            func faceSpan() -> Thickening? {
                guard isOnWall else { return nil }
                let spans = faces.map(\.span)
                let nearest = spans.filter { $0.start < middle && middle < $0.end }
                    .min { $0.depth(at: middle) < $1.depth(at: middle) }
                return nearest
                    ?? spans.filter { $0.start - thickness < middle && middle < $0.end + thickness }
                    .min { $0.depth(at: middle) < $1.depth(at: middle) }
            }
            let face = faceSpan()
            let stretches = clearStretches(
                of: base, from: start, to: end, targets: [face.map(Line.init) ?? Line(at0: thickness, slope: 0)],
                obstacles: face == nil ? beside : everyCloset + [theRoom], isRunPastCorner: !isOnWall)
            result += stretches.filter {
                face != nil || $0.startDepth != thickness || $0.endDepth != thickness
            }
        }
        result = merged(result)
        if before > -past.start {
            result.insert(Thickening(start: -past.start, end: before, startDepth: 0, endDepth: 0), at: 0)
        }
        if after < past.end {
            result.append(Thickening(start: length + after, end: length + past.end, startDepth: 0, endDepth: 0))
        }
        return result
    }

    /// The closet's own wall boxes, by edge number (1-based, the normalized outline's order): none for a stretch of a
    /// face the room's wall stands in front of. Each is up to `thickness` deep outside its edge and as high as the
    /// closet's ceiling, its corners closed as the room's are. A side that meets a face ends where the band of the
    /// room's wall closes the corner. Past the end of its door's wall, a face's box is no deeper than the face is behind
    /// the wall's line, so it never lies on the inside of the room's next wall.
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
        let otherClosets = (room.closets ?? []).filter { $0.id != closet.id }
        // The other closets, and the room's wall before each of their faces, whose doorways nothing may stand in.
        let others = (otherClosets.map(\.polygon) + otherClosets.flatMap { stretchesBeforeFaces(of: $0, in: room) })
            .map { Obstacle(edges: $0.edges, polygon: $0, share: 1) }
        // Each wall of the room counts half a thickness past its ends too, so a box that grows deeper beyond the room's
        // corner does so inside the band there, not level with the inside of the next wall. Without it,
        // `noWallsOfDifferentLooksLieOnOnePlane` fails for the closet in the notch.
        let theRoom = Obstacle(
            edges: room.outlinePolygon.edges.map { edge in
                Segment(
                    a: edge.a - edge.direction * (thickness / 2), b: edge.b + edge.direction * (thickness / 2))
            }, polygon: room.outlinePolygon, share: 0.5)

        /// How far the box of an edge runs on past the corner it shares with edge `neighbor`; negative where the band of
        /// the room's wall reaches past the corner, and the box starts after it.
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
                let isAtEnd = along > (face.span.start + face.span.end) / 2
                let left = isAtEnd ? wall.length - along : along
                let gap = -(corner - wall.start).dot(wall.inwardNormal)
                // The box starts where the room's wall ends: at the closet's face, or beyond it when that wall is drawn
                // deeper than the gap.
                guard left < thickness - 1e-9 else { return min(0, gap - minimumDepth) }
                let past = ShellGeometry.cornerExtensions(ofWall: face.wall, in: room, thickness: thickness)
                // At the room's own corner the wall's band runs on, `thickness` deep, and the box meets its outer face:
                // overlapping it would put the outer faces of both on one plane. With a closet's face reaching the
                // corner on the next wall too, no band is drawn there, and the box closes the corner itself.
                if left <= 1e-6, (isAtEnd ? past.end : past.start) > 0 {
                    let justPast = isAtEnd ? wall.length + 1e-4 : -1e-4
                    let isBandDrawn = !thickenings(ofWall: face.wall, in: room, thickness: thickness).contains {
                        $0.start < justPast && justPast < $0.end && $0.depth(at: justPast) <= 0
                    }
                    if isBandDrawn { return gap - thickness }
                }
                return gap - max(minimumDepth, min(gap, thickness / 2))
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
            var targets = [Line(at0: thickness, slope: 0)]
            for face in faces where face.edge == index {
                let wall = room.walls[face.wall]
                let gaps = [edge.a, edge.b].map { -($0 - wall.start).dot(wall.inwardNormal) }
                targets.append(Line(at0: gaps[0], slope: (gaps[1] - gaps[0]) / edge.length))
            }
            var pieces: [Prism] = []
            for stretch in bare[index] {
                var spans = [(start: stretch.start, end: stretch.end, isRunPastCorner: false)]
                if stretch.start <= 1e-6 {
                    let closing = reach(past: edge.a, incoming: edges[previous], outgoing: edge, neighbor: previous)
                    let reach = -base.run(past: 0, by: -closing, outOf: [room.outlinePolygon])
                    spans[0].start = max(stretch.start, -reach)
                    spans.insert((-reach, stretch.start, true), at: 0)
                }
                if stretch.end >= edge.length - 1e-6 {
                    let closing = reach(past: edge.b, incoming: edge, outgoing: edges[next], neighbor: next)
                    let reach = base.run(past: edge.length, by: closing, outOf: [room.outlinePolygon])
                    spans[spans.count - 1].end = min(stretch.end, edge.length + reach)
                    spans.append((stretch.end, edge.length + reach, true))
                }
                let drawn = spans.filter { $0.end - $0.start > 1e-9 }.flatMap { span in
                    clearStretches(
                        of: base, from: span.start, to: span.end, targets: targets, obstacles: obstacles,
                        isRunPastCorner: span.isRunPastCorner)
                }
                for piece in merged(drawn) where max(piece.startDepth, piece.endDepth) > 0 {
                    pieces.append(base.prism(piece, bottom: 0, top: closet.ceilingHeight))
                }
            }
            if !pieces.isEmpty { result.append((index + 1, pieces)) }
        }
        return result
    }

    /// What closes the room's outside corners where a closet's face is near one, by the index of the wall that ends
    /// there (decision 1511): the corner as deep on each wall's side as that wall is there, less the room, its doorways
    /// and its closets. Most of each is wall already; what is not, such as the space between closets behind both walls
    /// or a jamb at a door that ends at the corner, was open. None in a room without closets.
    static func cornerFillers(in room: Room, thickness: Double) -> [(wall: Int, piece: Prism)] {
        let closets = (room.closets ?? []).filter { $0.doorways(in: room) != nil }
        let faces = closets.flatMap { faces(of: $0, in: room) }
        guard !faces.isEmpty else { return [] }
        let walls = room.walls
        /// How deep wall `index` is drawn at `along`, one of its ends; `nil` when no face is near.
        func depth(ofWall index: Int, at along: Double) -> Double? {
            faces.filter {
                $0.wall == index && $0.span.start - thickness < along && along < $0.span.end + thickness
            }.map { max(thickness, $0.span.depth(at: min(max(along, $0.span.start), $0.span.end))) }.max()
        }
        // As high as the walls or higher, so nothing of them is left above.
        func column(_ base: [Vec2]) -> Prism { Prism(base: base, bottom: -1, top: 1000) }
        let openings = room.openings.compactMap { opening -> [Vec2]? in
            guard let wall = room.wall(opening.wallID), let segment = opening.segment(in: room) else { return nil }
            let outward = -wall.inwardNormal * thickness
            return [segment.a, segment.b, segment.b + outward, segment.a + outward]
        }
        let spaces =
            ([room.outline] + (room.closets ?? []).map(\.outline)).flatMap(ShellGeometry.triangulate)
            + closets.flatMap { stretchesBeforeFaces(of: $0, in: room) }.map(\.vertices) + openings
        return walls.indices.flatMap { index -> [(wall: Int, piece: Prism)] in
            let next = (index + 1) % walls.count
            let (incoming, outgoing) = (walls[index].segment.direction, walls[next].segment.direction)
            let depths = (depth(ofWall: index, at: walls[index].length), depth(ofWall: next, at: 0))
            // Only at an outside corner, and not one so sharp that its walls' bands stop short of closing it.
            guard depths.0 != nil || depths.1 != nil, incoming.cross(outgoing) < -1e-6,
                ShellGeometry.cornerExtension(incoming: incoming, outgoing: outgoing, thickness: 1) < 4
            else { return [] }
            let corner = walls[index].end
            let first = -walls[index].inwardNormal * (depths.0 ?? thickness)
            let second = -walls[next].inwardNormal * (depths.1 ?? thickness)
            // How far each wall's outer face runs on past its end to meet the other's.
            let turn = incoming.cross(outgoing)
            let firstRun = (second - first).cross(outgoing) / turn
            let secondRun = (second - first).cross(incoming) / turn
            let base: [Vec2]
            if firstRun > 1e-9, -secondRun > 1e-9 {
                base = [corner, corner + first, corner + first + incoming * firstRun, corner + second]
            } else {
                // Two walls far apart in depth at a corner far from square: the shallower one's outer face meets the
                // deeper one's end first, and the rest of that end is seen (decision 1800).
                let straightness = incoming.dot(outgoing)
                guard straightness > 1e-9 else { return [] }
                base =
                    first.length > second.length
                    ? [corner, corner + first.normalized * (second.length / straightness), corner + second]
                    : [corner, corner + first, corner + second.normalized * (first.length / straightness)]
            }
            let filler = Prism(base: base, bottom: 0, top: walls[index].height)
            return WallSolids.pieces([filler], without: spaces.map(column)).map { (index, $0) }
        }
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
            // An end of the face on the wall line, or before it by the tolerance validation allows, is the wall's own point.
            let behindWall = onFace.filter { ($0 - wall.start).dot(-wall.inwardNormal) > 1e-6 }
            guard !behindWall.isEmpty else { return nil }
            return (index + 1, [doorway.wallStart, doorway.wallEnd] + behindWall)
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

    /// The room's wall in front of each of the closet's faces that has a gap, in plan.
    private static func stretchesBeforeFaces(of closet: Closet, in room: Room) -> [Polygon] {
        faces(of: closet, in: room).compactMap { face in
            let wall = room.walls[face.wall]
            let ends = [max(0, face.span.start), min(wall.length, face.span.end)]
            let depths = ends.map { face.span.depth(at: $0) }
            guard ends[1] - ends[0] > 1e-6, depths.allSatisfy({ $0 > 1e-6 }) else { return nil }
            let onWall = ends.map { wall.start + wall.segment.direction * $0 }
            return Polygon(vertices: [
                onWall[0], onWall[1], onWall[1] - wall.inwardNormal * depths[1],
                onWall[0] - wall.inwardNormal * depths[0],
            ])
        }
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

        /// `distance` past `corner`, along the base or, when negative, against it, or half as far as the first of `spaces`
        /// the base runs into: a wall that ended right at a space would show its end on that space's own wall.
        func run(past corner: Double, by distance: Double, outOf spaces: [Polygon]) -> Double {
            let way: Double = distance < 0 ? -1 : 1
            let meetings = spaces.flatMap { space in
                let crossings = space.edges.compactMap { edge -> Double? in
                    let (first, second) = (depth(edge.a), depth(edge.b))
                    guard abs(second - first) > 1e-9, min(first, second) <= 1e-9, max(first, second) >= -1e-9 else {
                        return nil
                    }
                    let point = edge.a + (edge.b - edge.a) * (-first / (second - first))
                    return (along(point) - corner) * way
                }
                return ([0] + crossings).filter { met in
                    guard met > -1e-9, met <= abs(distance) + 1e-6 else { return false }
                    let beyond = origin + direction * (corner + (met + 1e-4) * way)
                    return space.contains(beyond) && space.distanceToBoundary(from: beyond) > 1e-6
                }
            }
            return meetings.min().map { min($0 / 2, abs(distance)) * way } ?? distance
        }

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
        /// Whether an edge beyond the depth asked for is no limit, though the wall's share of the gap to it is less.
        var limitsOnlyWithinTarget = false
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

    /// `base` from `start` to `end`, split so the depth changes evenly in each stretch: the least of `targets`, or less
    /// where an obstacle is nearer. A depth under `minimumDepth` becomes `minimumDepth`, or 0 on a run past a corner, which only
    /// closes the corner and is left out where there is no room for it.
    private static func clearStretches(
        of base: Base, from start: Double, to end: Double, targets: [Line], obstacles: [Obstacle], isRunPastCorner: Bool
    ) -> [Thickening] {
        // Between two cuts no outline starts, ends or crosses the base, so one edge is the nearest or two cross once.
        var cuts: [Double] = []
        var limits: [(from: Double, to: Double, line: Line, edge: Line?)] = []
        for obstacle in obstacles {
            for edge in obstacle.edges {
                let (first, second) = (base.along(edge.a), base.along(edge.b))
                cuts += [first, second]
                guard abs(second - first) > 1e-9 else { continue }
                let (firstDepth, secondDepth) = (base.depth(edge.a), base.depth(edge.b))
                let slope = (secondDepth - firstDepth) / (second - first)
                let line = Line(at0: firstDepth - slope * first, slope: slope)
                if let zero = line.crossing(Line(at0: 0, slope: 0)) { cuts.append(zero) }
                if obstacle.limitsOnlyWithinTarget { cuts += targets.compactMap { line.crossing($0) } }
                limits.append(
                    (
                        min(first, second), max(first, second),
                        Line(at0: line.at0 * obstacle.share, slope: line.slope * obstacle.share),
                        obstacle.limitsOnlyWithinTarget ? line : nil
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
            let asked = targets.map { $0(middle) }.min() ?? 0
            let lines =
                targets
                + limits.filter { limit in
                    limit.from < middle && middle < limit.to && limit.line(middle) > -1e-6
                        && (limit.edge.map { $0(middle) <= asked + 1e-9 } ?? true)
                }.map(\.line)
            var crossings = lines.compactMap { $0.crossing(least) }
            for (position, line) in lines.enumerated() {
                crossings += lines[(position + 1)...].compactMap { line.crossing($0) }
            }
            for (start, end) in intervals(from: from, to: to, cuts: crossings) {
                let middle = (start + end) / 2
                guard let nearest = lines.min(by: { $0(middle) < $1(middle) }) else { continue }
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
