import AtelierCore
import Foundation

/// The drawn walls of a room and of its closets, no two of which share any space (decision 1510). Pieces that did had
/// their tops on one plane, and at an inner corner one wall's end on the other's inside face, and flickered there.
struct WallSolids: Sendable {
    /// Each wall's pieces, in the room's order.
    private(set) var room: [[Prism]]
    /// Each closet's wall boxes by edge number (`ClosetGeometry.wallPieces`), in the order of `closets`.
    private(set) var closets: [[(edge: Int, pieces: [Prism])]]

    /// Two walls that meet share their corner along the line between its inside and its outside, each keeping its own
    /// half. Everywhere else the earlier piece keeps the space both had: the room's walls in order, then the closets'.
    /// What the pieces fill together is what they filled before, but for the corners `cornerFillers` closes.
    init(room: Room, closets: [Closet], thickness: Double) {
        let walls = room.walls
        self.room = walls.indices.map { index in
            ShellGeometry.wallPieces(
                of: index, in: room, thickness: thickness,
                thickenings: ClosetGeometry.thickenings(ofWall: index, in: room, thickness: thickness))
        }
        self.closets = []
        for index in walls.indices { shareCorner(afterWall: index, of: walls) }
        for index in walls.indices {
            for earlier in 0..<index { self.room[index] = Self.pieces(self.room[index], without: self.room[earlier]) }
        }
        var drawn = Array(self.room.joined())
        self.closets = closets.map { closet in
            ClosetGeometry.wallPieces(of: closet, in: room, thickness: thickness).compactMap { wall in
                let pieces = Self.pieces(wall.pieces, without: drawn)
                drawn += pieces
                return pieces.isEmpty ? nil : (wall.edge, pieces)
            }
        }
        for filler in ClosetGeometry.cornerFillers(in: room, thickness: thickness) {
            let pieces = Self.pieces([filler.piece], without: drawn)
            drawn += pieces
            self.room[filler.wall] += pieces
        }
    }

    /// Splits what wall `index` and the next both fill along the line between their corner's inside and its outside.
    private mutating func shareCorner(afterWall index: Int, of walls: [Wall]) {
        let next = (index + 1) % walls.count
        let across = -(walls[index].inwardNormal + walls[next].inwardNormal)
        guard next != index, across.length > 1e-6 else { return }
        let corner = walls[index].end
        // Square to the shared line, toward the wall that ends here.
        var toward = Vec2(x: across.z, z: -across.x).normalized
        if toward.dot(walls[index].segment.direction) > 0 { toward = -toward }
        func half(_ pieces: [Prism], _ side: Vec2) -> [Prism] {
            pieces.compactMap { piece in
                let base = ConvexCut.clip(piece.base, from: corner, toward: side)
                return ConvexCut.isSolid(base) ? Prism(base: base, bottom: piece.bottom, top: piece.top) : nil
            }
        }
        let (ending, starting) = (room[index], room[next])
        room[index] = Self.pieces(ending, without: half(starting, -toward))
        room[next] = Self.pieces(starting, without: half(ending, toward))
    }

    /// What is left of `pieces` outside every one of `others`.
    static func pieces(_ pieces: [Prism], without others: [Prism]) -> [Prism] {
        others.reduce(pieces) { left, other in left.flatMap { ConvexCut.subtract(other, from: $0) } }
    }
}

/// Convex polygons and the prisms on them, cut by lines and by each other.
enum ConvexCut {
    /// 1 µm: what is thinner is dropped, and what overlaps by less only touches.
    static let tolerance = 1e-6

    /// The part of a convex polygon on the side of the line through `origin` that `side`, a unit vector square to the
    /// line, points to.
    static func clip(_ polygon: [Vec2], from origin: Vec2, toward side: Vec2) -> [Vec2] {
        var result: [Vec2] = []
        for (index, point) in polygon.enumerated() {
            let next = polygon[(index + 1) % polygon.count]
            let here = (point - origin).dot(side)
            let there = (next - origin).dot(side)
            if here >= -1e-9 { result.append(point) }
            if (here > 1e-9 && there < -1e-9) || (here < -1e-9 && there > 1e-9) {
                let crossing = point + (next - point) * (here / (here - there))
                // A coordinate that is 0 but for rounding is written as 0.
                func cleaned(_ value: Double) -> Double { abs(value) < 1e-12 ? 0 : value }
                result.append(Vec2(x: cleaned(crossing.x), z: cleaned(crossing.z)))
            }
        }
        return result
    }

    /// Whether a convex polygon is more than a line or a sliver.
    static func isSolid(_ polygon: [Vec2]) -> Bool {
        guard polygon.count >= 3 else { return false }
        let longest = polygon.indices.map { polygon[$0].distance(to: polygon[($0 + 1) % polygon.count]) }.max() ?? 0
        return ConvexShape(vertices: polygon).area > longest * tolerance
    }

    /// The unit vector out of a convex shape at one of its edges. The shape runs counterclockwise from above, so its
    /// outside is to the direction's (−z, x) side.
    private static func outward(of edge: Segment) -> Vec2 {
        Vec2(x: -edge.direction.z, z: edge.direction.x)
    }

    /// `prism` without the space `other` fills, as prisms: `prism` itself when the two at most touch.
    static func subtract(_ other: Prism, from prism: Prism) -> [Prism] {
        let bottom = max(prism.bottom, other.bottom)
        let top = min(prism.top, other.top)
        let base = ConvexShape(vertices: prism.base)
        guard top - bottom > tolerance, base.overlaps(ConvexShape(vertices: other.base), tolerance: tolerance) else {
            return [prism]
        }
        // Only what both fill is cut out, so a side of `other` outside the prism splits nothing.
        let shared = base.edges.filter { $0.length > 1e-9 }.reduce(other.base) { left, edge in
            clip(left, from: edge.a, toward: -outward(of: edge))
        }
        guard isSolid(shared) else { return [prism] }
        var result: [Prism] = []
        if bottom - prism.bottom > tolerance {
            result.append(Prism(base: prism.base, bottom: prism.bottom, top: bottom))
        }
        var rest = prism.base
        for edge in ConvexShape(vertices: shared).edges where edge.length > 1e-9 {
            let outside = clip(rest, from: edge.a, toward: outward(of: edge))
            if isSolid(outside) { result.append(Prism(base: outside, bottom: bottom, top: top)) }
            rest = clip(rest, from: edge.a, toward: -outward(of: edge))
            guard isSolid(rest) else { break }
        }
        if prism.top - top > tolerance {
            result.append(Prism(base: prism.base, bottom: top, top: prism.top))
        }
        return result
    }
}
