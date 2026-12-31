import AtelierCore
import Foundation

/// A point in the room's frame: meters, Y up, +x and +z as in plan.
struct Vec3: Equatable, Sendable {
    var x: Double
    var y: Double
    var z: Double

    init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    init(_ plan: Vec2, y: Double) {
        self.init(x: plan.x, y: y, z: plan.z)
    }

    static func - (lhs: Vec3, rhs: Vec3) -> Vec3 { Vec3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z) }

    func dot(_ other: Vec3) -> Double { x * other.x + y * other.y + z * other.z }

    func cross(_ other: Vec3) -> Vec3 {
        Vec3(x: y * other.z - z * other.y, y: z * other.x - x * other.z, z: x * other.y - y * other.x)
    }
}

/// A convex polygon in plan swept straight up from `bottom` to `top`: a wall piece, a fixed feature, an item's box.
struct Prism: Equatable, Sendable {
    var base: [Vec2]
    var bottom: Double
    var top: Double

    /// The box of `box` from `bottom` to `top`.
    init(_ box: OrientedBox, bottom: Double, top: Double) {
        self.init(base: box.corners, bottom: bottom, top: top)
    }

    init(base: [Vec2], bottom: Double, top: Double) {
        self.base = base
        self.bottom = bottom
        self.top = top
    }
}

/// A polygon mesh as USD stores it: points, one normal per point, and faces as counts and indices. Every face has
/// points of its own, so each face is shaded flat whatever the renderer does with the normals.
///
/// A face may carry an image (decision 824): its points then have texture coordinates, and its index is in
/// `imageFaces`; every other point's coordinate is zero.
struct MeshData: Equatable, Sendable {
    var points: [Vec3] = []
    var normals: [Vec3] = []
    var faceVertexCounts: [Int32] = []
    var faceVertexIndices: [Int32] = []
    /// One per point, `x` the image's `s` and `z` its `t`; zero for a face without the image.
    var textureCoordinates: [Vec2] = []
    /// The faces that carry the image, in order.
    var imageFaces: [Int32] = []

    var isEmpty: Bool { faceVertexCounts.isEmpty }

    /// Adds one planar face whose front faces `normal`. The corners are reordered, if need be, so they run
    /// counterclockwise seen from the front, as USD's default right-handed orientation reads them. With
    /// `textureCoordinates`, one per corner, the face carries the image.
    mutating func addFace(_ corners: [Vec3], normal: Vec3, textureCoordinates: [Vec2]? = nil) {
        guard corners.count >= 3 else { return }
        var ordered = corners
        var coordinates = textureCoordinates ?? Array(repeating: Vec2.zero, count: corners.count)
        let winding = (corners[1] - corners[0]).cross(corners[2] - corners[0])
        if winding.dot(normal) < 0 {
            ordered.reverse()
            coordinates.reverse()
        }
        if textureCoordinates != nil { imageFaces.append(Int32(faceVertexCounts.count)) }
        self.textureCoordinates += coordinates
        let first = Int32(points.count)
        points += ordered
        // Adding 0 turns a negative zero into 0, so the file never reads `-0`.
        let unit = Vec3(x: normal.x + 0, y: normal.y + 0, z: normal.z + 0)
        normals += Array(repeating: unit, count: ordered.count)
        faceVertexCounts.append(Int32(ordered.count))
        faceVertexIndices += (0..<Int32(ordered.count)).map { first + $0 }
    }

    /// Adds one face whose front is toward `facing`, shaded with a normal of its own at each corner, so that neighbors
    /// that share them look like one curved surface.
    mutating func addFace(_ corners: [Vec3], facing: Vec3, normals: [Vec3]) {
        guard corners.count >= 3, normals.count == corners.count else { return }
        let start = self.normals.count
        let isReversed = (corners[1] - corners[0]).cross(corners[2] - corners[0]).dot(facing) < 0
        addFace(corners, normal: facing)
        let ordered = isReversed ? normals.reversed() : normals
        self.normals.replaceSubrange(
            start..., with: ordered.map { Vec3(x: $0.x + 0, y: $0.y + 0, z: $0.z + 0) })
    }

    /// Adds the six (or more) faces of a prism with a convex base. `image` gives a face's texture coordinates, one per
    /// corner, from its corners and its normal, or `nil` for a face without the image.
    mutating func addPrism(_ prism: Prism, image: ((_ corners: [Vec3], _ normal: Vec3) -> [Vec2]?)? = nil) {
        let base = prism.base
        guard base.count >= 3, prism.top - prism.bottom > 1e-9 else { return }
        let center = base.reduce(Vec2.zero, +) * (1 / Double(base.count))
        func add(_ corners: [Vec3], normal: Vec3) {
            addFace(corners, normal: normal, textureCoordinates: image?(corners, normal))
        }
        add(base.map { Vec3($0, y: prism.top) }, normal: Vec3(x: 0, y: 1, z: 0))
        add(base.map { Vec3($0, y: prism.bottom) }, normal: Vec3(x: 0, y: -1, z: 0))
        for index in base.indices {
            let a = base[index]
            let b = base[(index + 1) % base.count]
            let edge = b - a
            guard edge.length > 1e-9 else { continue }
            var outward = Vec2(x: edge.z, z: -edge.x).normalized
            if outward.dot(a - center) < 0 { outward = -outward }
            add(
                [Vec3(a, y: prism.bottom), Vec3(b, y: prism.bottom), Vec3(b, y: prism.top), Vec3(a, y: prism.top)],
                normal: Vec3(x: outward.x, y: 0, z: outward.z))
        }
    }

    /// Adds a flat polygon at height `y`, split into triangles, facing up or down. With `textureCoordinates`, which
    /// gives a plan point's image coordinate (`x` the image's `s`, `z` its `t`), every triangle carries the image
    /// (decision 1185).
    mutating func addPolygon(
        _ polygon: [Vec2], y: Double, facingUp: Bool, textureCoordinates: ((Vec2) -> Vec2)? = nil
    ) {
        let normal = Vec3(x: 0, y: facingUp ? 1 : -1, z: 0)
        for triangle in ShellGeometry.triangulate(polygon) {
            addFace(
                triangle.map { Vec3($0, y: y) }, normal: normal,
                textureCoordinates: textureCoordinates.map { triangle.map($0) })
        }
    }

    /// Adds another mesh's faces after this one's.
    mutating func append(_ other: MeshData) {
        let (firstPoint, firstFace) = (Int32(points.count), Int32(faceVertexCounts.count))
        points += other.points
        normals += other.normals
        textureCoordinates += other.textureCoordinates
        faceVertexCounts += other.faceVertexCounts
        faceVertexIndices += other.faceVertexIndices.map { $0 + firstPoint }
        imageFaces += other.imageFaces.map { $0 + firstFace }
    }

    /// The smallest and largest coordinates of the points, USD's `extent`.
    var extent: (min: Vec3, max: Vec3) {
        var low = Vec3(x: .infinity, y: .infinity, z: .infinity)
        var high = Vec3(x: -.infinity, y: -.infinity, z: -.infinity)
        for point in points {
            low = Vec3(x: min(low.x, point.x), y: min(low.y, point.y), z: min(low.z, point.z))
            high = Vec3(x: max(high.x, point.x), y: max(high.y, point.y), z: max(high.z, point.z))
        }
        return (low, high)
    }
}

/// How a wall carries its image (decisions 824 and 1185): its quarter turns, and for a tiled image its tile, how far
/// along the room's walls the wall starts (`before`, 0 for a wall with a finish of its own) and the room's ceiling
/// height, where every repeat's top edge sits.
struct WallImage: Equatable, Sendable {
    var quarterTurns: Int
    var tile: SurfaceTile?
    var before: Double
    var ceilingHeight: Double

    init(quarterTurns: Int, tile: SurfaceTile? = nil, before: Double = 0, ceilingHeight: Double = 0) {
        self.quarterTurns = quarterTurns
        self.tile = tile
        self.before = before
        self.ceilingHeight = ceilingHeight
    }
}

/// The room's shell as prisms and polygons, in the room's frame.
enum ShellGeometry {
    /// The pieces of one wall: a band `thickness` deep on the outside of the wall line, from the floor to the wall's
    /// height, with a gap for each opening in it.
    ///
    /// Every opening leaves a gap from its sill to its head (`sillHeight + height`), whatever its kind; the wall above
    /// a head and below a sill stays, so a passage set above the floor, a pass-through, keeps the wall under it, and a
    /// door or passage on the floor (sill 0) is a gap from the floor (decision 630). At a convex corner the band runs on past
    /// the corner by `thickness × tan(turn / 2)`, which closes the corner exactly (`thickness` at a right angle): the
    /// line it runs along lies outside the room there. At a reflex corner, such as an L-shaped room's inner corner,
    /// it stops at the corner, since running on would take it into the room. `WallSolids` then shares out what two
    /// walls both fill.
    ///
    /// In each of `thickenings` the band has that stretch's own depth instead, its sills and lintels too, so a jamb is as
    /// deep as the wall (`ClosetGeometry.thickenings`, decision 1437).
    static func wallPieces(
        of index: Int, in room: Room, thickness: Double, thickenings: [ClosetGeometry.Thickening] = []
    ) -> [Prism] {
        let walls = room.walls
        let wall = walls[index]
        let length = wall.length
        guard length > 1e-9 else { return [] }
        let direction = wall.segment.direction
        let outward = -wall.inwardNormal
        let past = cornerExtensions(ofWall: index, in: room, thickness: thickness)
        let height = wall.height

        func band(from start: Double, to end: Double, bottom: Double, top: Double) -> [Prism] {
            guard end - start > 1e-9, top - bottom > 1e-9 else { return [] }
            let cuts = thickenings.flatMap { [$0.start, $0.end] }.filter { $0 > start && $0 < end }
            let ends = [start] + cuts.sorted() + [end]
            return zip(ends, ends.dropFirst()).compactMap { from, to in
                guard to - from > 1e-9 else { return nil }
                let middle = (from + to) / 2
                let own = thickenings.first { $0.start < middle && middle < $0.end }
                let fromDepth = own?.depth(at: from) ?? thickness
                let toDepth = own?.depth(at: to) ?? thickness
                guard max(fromDepth, toDepth) > 0 else { return nil }
                let a = wall.start + direction * from
                let b = wall.start + direction * to
                return Prism(base: [a, b, b + outward * toDepth, a + outward * fromDepth], bottom: bottom, top: top)
            }
        }

        let openings = room.openings.filter { $0.wallID == wall.id }
            .map { opening -> (start: Double, end: Double, opening: Opening) in
                (max(0, opening.offset), min(length, opening.offset + opening.width), opening)
            }
            .filter { $0.end > $0.start }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }

        var pieces: [Prism] = []
        var cursor = -past.start
        for gap in openings {
            pieces += band(from: cursor, to: gap.start, bottom: 0, top: height)
            cursor = max(cursor, gap.end)
            let opening = gap.opening
            let head = min(height, opening.sillHeight + opening.height)
            pieces += band(from: gap.start, to: gap.end, bottom: 0, top: min(height, opening.sillHeight))
            pieces += band(from: gap.start, to: gap.end, bottom: head, top: height)
        }
        pieces += band(from: cursor, to: length + past.end, bottom: 0, top: height)
        return pieces
    }

    /// Adds wall `index`'s `pieces` (`WallSolids`) to `mesh`. With `image`, the wall carries an image (decision 824): a
    /// piece that runs past a corner along the wall line is split there, so the part past it carries none, and every
    /// face on the wall line facing into the room carries the image. An untiled image is stretched over the wall's
    /// whole rectangle: `u` from the wall's `end` (0) to its `start` (1), so it reads unmirrored from inside the room,
    /// `v` from the floor (0) to the wall's height (1), turned `quarterTurns` clockwise. A tiled one is repeated at its
    /// tile's size (`SurfaceTexture.tiledWall`, decision 1185): `u` in tile widths from `image.before` meters ahead of
    /// the wall's start, `v` in tile heights from the room's ceiling. An opening's gap has no face, so it shows no image;
    /// a sill's and a lintel's inside faces show the part of the image that would be there.
    static func addWall(_ index: Int, in room: Room, pieces: [Prism], image: WallImage?, to mesh: inout MeshData) {
        guard let image else {
            for piece in pieces { mesh.addPrism(piece) }
            return
        }
        let wall = room.walls[index]
        let length = wall.length
        let direction = wall.segment.direction
        let inward = wall.inwardNormal
        func along(_ point: Vec2) -> Double { (point - wall.start).dot(direction) }
        func isOnLine(_ point: Vec2) -> Bool { abs((point - wall.start).dot(inward)) < 1e-9 }
        func coordinates(_ corners: [Vec3], _ normal: Vec3) -> [Vec2]? {
            guard abs(normal.x - inward.x) < 1e-9, abs(normal.z - inward.z) < 1e-9, abs(normal.y) < 1e-9,
                corners.map({ Vec2(x: $0.x, z: $0.z) }).allSatisfy({
                    isOnLine($0) && along($0) > -1e-9 && along($0) < length + 1e-9
                })
            else { return nil }
            return corners.map { corner in
                let distance = along(Vec2(x: corner.x, z: corner.z))
                let st =
                    if let tile = image.tile {
                        SurfaceTexture.tiledWall(
                            along: distance, y: corner.y, before: image.before, ceilingHeight: image.ceilingHeight,
                            tile: tile, quarterTurns: image.quarterTurns)
                    } else {
                        SurfaceTexture.coordinate(
                            u: 1 - distance / length, v: corner.y / wall.height, quarterTurns: image.quarterTurns)
                    }
                return Vec2(x: st.s, z: st.t)
            }
        }
        for piece in pieces {
            var bases = [piece.base]
            for (end, outside) in [(wall.start, -direction), (wall.end, direction)] {
                let runsPast = piece.base.contains { isOnLine($0) && ($0 - end).dot(outside) > 1e-9 }
                guard runsPast else { continue }
                bases = bases.flatMap { base in
                    [outside, -outside].map { ConvexCut.clip(base, from: end, toward: $0) }
                        .filter(ConvexCut.isSolid)
                }
            }
            for base in bases {
                mesh.addPrism(Prism(base: base, bottom: piece.bottom, top: piece.top), image: coordinates)
            }
        }
    }

    /// How far wall `index`'s band runs past its start and its end.
    static func cornerExtensions(
        ofWall index: Int, in room: Room, thickness: Double
    ) -> (start: Double, end: Double) {
        let walls = room.walls
        let direction = walls[index].segment.direction
        let previous = walls[(index + walls.count - 1) % walls.count].segment.direction
        let next = walls[(index + 1) % walls.count].segment.direction
        return (
            cornerExtension(incoming: previous, outgoing: direction, thickness: thickness),
            cornerExtension(incoming: direction, outgoing: next, thickness: thickness)
        )
    }

    /// How far a wall's band runs past a corner so it meets the next wall's band: `thickness × tan(turn / 2)` at a
    /// convex corner, at most four times `thickness` (a corner sharper than about 28° is left partly open rather than
    /// grown a long spike), and 0 at a reflex or straight corner.
    static func cornerExtension(incoming: Vec2, outgoing: Vec2, thickness: Double) -> Double {
        // Outlines run counterclockwise from above, where a counterclockwise turn has a negative cross product.
        guard incoming.cross(outgoing) < -1e-9 else { return 0 }
        let turn = acos(min(1, max(-1, incoming.dot(outgoing))))
        return min(thickness * tan(turn / 2), 4 * thickness)
    }

    /// Splits a simple polygon into triangles by ear clipping, deterministically: the first ear in vertex order is cut
    /// each time.
    static func triangulate(_ polygon: [Vec2]) -> [[Vec2]] {
        var remaining = polygon
        guard remaining.count >= 3 else { return [] }
        let orientation: Double = Polygon(vertices: polygon).signedArea < 0 ? -1 : 1
        var triangles: [[Vec2]] = []
        while remaining.count > 3 {
            let count = remaining.count
            let ear = (0..<count).first { index in
                let a = remaining[(index + count - 1) % count]
                let b = remaining[index]
                let c = remaining[(index + 1) % count]
                // A convex vertex turns the same way as the polygon runs (the shoelace sum and `cross` agree in sign).
                guard (b - a).cross(c - b) * orientation > 1e-12 else { return false }
                return !remaining.enumerated().contains { other, point in
                    other != index && other != (index + count - 1) % count && other != (index + 1) % count
                        && contains(point, triangle: a, b, c)
                }
            }
            // A polygon with no ear is degenerate; cut the first vertex so the loop ends.
            let index = ear ?? 0
            triangles.append([
                remaining[(index + count - 1) % count], remaining[index], remaining[(index + 1) % count],
            ])
            remaining.remove(at: index)
        }
        triangles.append(remaining)
        return triangles
    }

    /// Whether `point` lies inside the triangle or on its edge.
    private static func contains(_ point: Vec2, triangle a: Vec2, _ b: Vec2, _ c: Vec2) -> Bool {
        let d1 = (b - a).cross(point - a)
        let d2 = (c - b).cross(point - b)
        let d3 = (a - c).cross(point - c)
        let hasNegative = d1 < -1e-12 || d2 < -1e-12 || d3 < -1e-12
        let hasPositive = d1 > 1e-12 || d2 > 1e-12 || d3 > 1e-12
        return !(hasNegative && hasPositive)
    }
}
