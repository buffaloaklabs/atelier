import Foundation

/// A free run along a wall: from `start` to `end`, in meters from the wall's start, an item of the depth asked for can
/// stand with its back against the wall.
public struct WallSlot: Codable, Sendable, Equatable {
    public var wallID: String
    public var start: Double
    public var end: Double

    public init(wallID: String, start: Double, end: Double) {
        self.wallID = wallID
        self.start = start
        self.end = end
    }

    /// The run's length in meters.
    public var length: Double {
        end - start
    }
}

/// The free runs along a room's walls (`find(in:occupied:depth:height:)`).
public enum WallSlots {
    /// The shortest run `find` reports: 0.3 m (about 12″), the narrowest floor item `FurnitureKind.typicalSize` lists (a
    /// plant, a floor lamp, `other`). A shorter run holds nothing, such as the 0.13 m of the bay's `wall-5` beside its
    /// window's zone. Source: interpretation.
    public static let minimumLength = 0.3

    /// The runs along each wall where an item `depth` deep and `height` tall can stand with its back on the wall: the
    /// parts of the band `depth` deep along the wall that stay inside the room and clear of every opening's approach
    /// area and swing sectors, every window's zone when the item rises more than `windowSillAllowance` above that
    /// window's sill, every fireplace's clear area, every floor-blocking fixed feature and every `occupied` box.
    ///
    /// A point along the wall is free when the line from it straight into the room, `depth` long, touches none of those
    /// but at its edge, so an item as wide as a run and centered in it at `RoomDirections.yaw(backTo:)`, back on the
    /// wall, is clear of all of them. Sorted by wall order, then `start`; runs shorter than `minimumLength` are left
    /// out.
    public static func find(in prepared: PreparedRoom, occupied: [OrientedBox], depth: Double, height: Double)
        -> [WallSlot]
    {
        let room = prepared.room
        let constants = prepared.constants
        // Everything a band may not enter, as polygons.
        var blockers: [Polygon] = []
        for opening in room.openings {
            if let area = prepared.approachAreas[opening.id] { blockers.append(area) }
            for sector in prepared.swingSectors[opening.id] ?? [] {
                blockers.append(Polygon(vertices: sector.vertices))
            }
            if opening.kind == .window, height > opening.sillHeight + constants.windowSillAllowance + 1e-9,
                let zone = prepared.windowZones[opening.id]
            {
                blockers.append(zone)
            }
        }
        for feature in room.fixedFeatures {
            if feature.blocksFloor { blockers.append(Polygon(vertices: feature.footprint.shape.vertices)) }
            if let fireplace = prepared.fireplaceAreas[feature.id] { blockers.append(fireplace.area) }
        }
        blockers += occupied.map { Polygon(vertices: $0.shape.vertices) }
        return runs(in: room, depth: depth, blockers: { _ in blockers }, spans: { _ in [] })
    }

    /// The runs along each wall where a wall-mounted item `depth` deep, hanging from `bottom` to `top` above the floor,
    /// can hang with its back on the wall: the parts of the band `depth` deep along the wall that stay inside the room
    /// and clear of every `occupied` box and of the span of every opening in that wall whose height range meets
    /// `bottom ..< top`.
    ///
    /// These are what `containment` and `noOverlap` read for a wall-mounted item, so the caller passes as `occupied`
    /// only the placed items whose height range meets the item's. `noOverlap` accepts two footprints that penetrate by
    /// at most `containmentTolerance`, so a piece may hang within 1 cm of another (entry 171's difference):
    ///
    /// - A box square to the wall blocks where a piece in the band would penetrate it by more than the tolerance, which
    ///   for two boxes square to each other is where they overlap by more than it both along the wall and out from it.
    ///   Out from the wall, the band and the box must overlap by more than the tolerance, or the box blocks nothing.
    ///   Along the wall, a box at most the tolerance long blocks nothing; one more than twice the tolerance long blocks
    ///   its span less the tolerance at each end. One between, such as a box 1.5 cm long, still blocks a piece hung
    ///   across it: the run before it ends at its near end plus the tolerance and the run after it starts at its far
    ///   end less the tolerance, so the two runs overlap by less than 1 cm and no piece spans both.
    /// - A box turned to the wall is shrunk by the tolerance on every side, or by less than half its side where that
    ///   side is at most twice the tolerance, so it still blocks; the runs may refuse a little that the rule accepts.
    ///
    /// An opening's approach area and swing, a window's zone, a fixed feature's footprint and a fireplace's clear area
    /// are floor blockers and do not block a piece that hangs above them. Sorted and trimmed as
    /// `find(in:occupied:depth:height:)`'s runs are.
    public static func findForWallMount(
        in prepared: PreparedRoom, occupied: [OrientedBox], depth: Double, bottom: Double, top: Double
    ) -> [WallSlot] {
        let room = prepared.room
        let tolerance = prepared.constants.containmentTolerance
        func square(_ box: OrientedBox, to wall: Wall) -> Bool {
            let direction = wall.segment.direction
            return abs(box.right.cross(direction)) < 1e-9 || abs(box.forward.cross(direction)) < 1e-9
        }
        return runs(
            in: room, depth: depth,
            blockers: { wall in
                occupied.filter { !square($0, to: wall) }.map { box in
                    func inset(_ side: Double) -> Double { -min(tolerance, side / 2 - 1e-6) }
                    let shrunk = box.expanded(
                        front: inset(box.depth), back: inset(box.depth), left: inset(box.width),
                        right: inset(box.width))
                    return Polygon(vertices: shrunk.shape.vertices)
                }
            },
            spans: { wall in
                let openings = room.openings.compactMap { opening -> Blocked? in
                    guard opening.wallID == wall.id else { return nil }
                    let low = max(bottom, opening.sillHeight)
                    let high = min(top, opening.sillHeight + opening.height)
                    guard high - low > 1e-9 else { return nil }
                    return Blocked(opening.offset, opening.offset + opening.width)
                }
                let boxes = occupied.filter { square($0, to: wall) }.compactMap { box -> Blocked? in
                    let along = box.corners.map { ($0 - wall.start).dot(wall.segment.direction) }
                    let out = box.corners.map { ($0 - wall.start).dot(wall.inwardNormal) }
                    // How far the band and the box overlap out from the wall: the most a piece in the band can
                    // penetrate it that way.
                    guard min(depth, out.max()!) - max(0, out.min()!) > tolerance + 1e-9 else { return nil }
                    let (low, high) = (along.min()!, along.max()!)
                    let length = high - low
                    guard length > tolerance + 1e-9 else { return nil }
                    // More than twice the tolerance long, the run before ends where the run after would start less
                    // its overlap; shorter, the two cross.
                    return Blocked(low + tolerance, high - tolerance)
                }
                return openings + boxes
            })
    }

    /// Where something along a wall stops the run before it (`ends`) and where the run after it may start (`resumes`),
    /// in meters from the wall's start. `resumes` may come before `ends`: a box between the tolerance and twice it long
    /// lets the runs on either side overlap, since a piece may reach into either end of it but not span it.
    struct Blocked {
        var ends: Double
        var resumes: Double

        init(_ ends: Double, _ resumes: Double) {
            self.ends = ends
            self.resumes = resumes
        }
    }

    /// The runs of each wall's band `depth` deep left clear of `blockers(wall)`, of the other walls crossing the band,
    /// and of the spans `spans(wall)` along it, longer than `minimumLength`.
    private static func runs(
        in room: Room, depth: Double, blockers: (Wall) -> [Polygon], spans: (Wall) -> [Blocked]
    ) -> [WallSlot] {
        var slots: [WallSlot] = []
        for wall in room.walls where wall.length > 1e-9 && depth > 0 {
            let length = wall.length
            let direction = wall.segment.direction
            let normal = wall.inwardNormal
            // The band, a hair smaller on every side, so what only touches it does not block it.
            let inset = 1e-9
            let a = wall.start + direction * inset + normal * inset
            let b = wall.start + direction * (length - inset) + normal * inset
            let band = [a, b, b + normal * (depth - 2 * inset), a + normal * (depth - 2 * inset)]
            func along(_ point: Vec2) -> Double { (point - wall.start).dot(direction) }
            var blocked = spans(wall)
            for blocker in blockers(wall) {
                let shared = blocker.clipped(toConvex: band)
                guard shared.area > 1e-9 else { continue }
                let positions = shared.vertices.map(along)
                blocked.append(Blocked(positions.min()!, positions.max()!))
            }
            // Other walls crossing the band: the line into the room from those points would leave it.
            for other in room.walls where other.id != wall.id {
                guard let piece = clip(other.segment, toConvex: band), piece.length > 1e-9 else { continue }
                let positions = [along(piece.a), along(piece.b)]
                blocked.append(Blocked(positions.min()!, positions.max()!))
            }
            var cursor = 0.0
            // The cursor is where the next run may start: past every span's `resumes` so far, which for a crossed span
            // lies before the end of the run just closed, so the two overlap.
            for range in blocked.sorted(by: { $0.ends < $1.ends }) {
                if range.ends - cursor >= minimumLength - 1e-9 {
                    slots.append(WallSlot(wallID: wall.id, start: cursor, end: min(range.ends, length)))
                }
                cursor = max(cursor, range.resumes)
            }
            if length - cursor >= minimumLength - 1e-9 {
                slots.append(WallSlot(wallID: wall.id, start: cursor, end: length))
            }
        }
        return slots.map { slot in
            WallSlot(wallID: slot.wallID, start: max(0, clean(slot.start)), end: clean(slot.end))
        }
    }

    /// The part of `segment` inside the convex polygon `clip` (vertices in either winding), or `nil`.
    static func clip(_ segment: Segment, toConvex clip: [Vec2]) -> Segment? {
        let clip = shoelaceSum(clip) > 0 ? Array(clip.reversed()) : clip
        var low = 0.0
        var high = 1.0
        let span = segment.b - segment.a
        for edge in polygonEdges(clip) where edge.length > 1e-12 {
            // Counterclockwise from above, inside an edge is where the cross product is not positive.
            let direction = edge.b - edge.a
            let start = direction.cross(segment.a - edge.a)
            let change = direction.cross(span)
            if abs(change) < 1e-15 {
                if start > 0 { return nil }
                continue
            }
            let t = -start / change
            if change > 0 { high = min(high, t) } else { low = max(low, t) }
            if low > high { return nil }
        }
        return Segment(a: segment.a + span * low, b: segment.a + span * high)
    }

    /// Rounds away the band's 1e-9 m inset and floating-point dust.
    private static func clean(_ value: Double) -> Double {
        (value * 1e7).rounded() / 1e7
    }
}
