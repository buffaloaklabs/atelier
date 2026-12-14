import Foundation

/// A plan wall slid onto the real wall the headset sees (decision 841).
public struct SnappedWall: Sendable, Equatable {
    public var wallID: String
    /// Meters the wall's line is slid toward the inside of the room (negative: outward), in the room's frame.
    public var slide: Double
    /// False when no detected wall was near: the plan's line is kept, `slide` 0.
    public var snapped: Bool

    public init(wallID: String, slide: Double, snapped: Bool) {
        self.wallID = wallID
        self.slide = slide
        self.snapped = snapped
    }
}

/// Where a wall's paint stands, in the room's frame (decision 841): a line parallel to the plan wall and the span of
/// it the paint covers.
public struct WallPanel: Sendable, Equatable {
    public var wallID: String
    /// The plan wall's `start` projected onto the panel's line, room frame.
    public var origin: Vec2
    /// Unit, the plan wall's direction from `start` to `end`.
    public var direction: Vec2
    /// The panel's ends, as meters along `direction` from `origin`.
    public var along: ClosedRange<Double>
    public var snapped: Bool

    public init(wallID: String, origin: Vec2, direction: Vec2, along: ClosedRange<Double>, snapped: Bool) {
        self.wallID = wallID
        self.origin = origin
        self.direction = direction
        self.along = along
        self.snapped = snapped
    }

    /// The unit normal toward the inside of the room, the way the paint faces.
    public var inward: Vec2 { Vec2(x: direction.z, z: -direction.x) }
}

/// Each plan wall moved onto the real wall the headset sees, and stood a paint depth in front of it (decision 841).
/// Geometry only: it reads walls and detected segments, never a finish. Its thresholds are first guesses, to be tuned
/// on the owner's rooms.
public enum WallSnap {
    /// The farthest a detected wall's middle may lie from the plan wall's line, either side, and still be it. A
    /// bookcase front 30 cm out never is.
    public static let maximumDistance = 0.12
    /// The most a detected wall may be turned from the plan wall, either way round.
    public static let maximumAngleDegrees = 3.0
    /// The least length of the plan wall a detected wall must lie along: half a meter seen above a sofa is enough.
    public static let minimumOverlap = 0.5
    /// A new slide within this of the one in force keeps the one in force, so the paint does not shimmer.
    public static let hold = 0.01
    /// Neighbors within this many degrees of parallel do not meet in a corner: the plan's end is kept.
    public static let parallelDegrees = 20.0
    /// The farthest a panel's end may move from the plan's end to meet its neighbor.
    public static let maximumEndMove = 0.3

    /// One entry per wall, in wall order. A detected segment (world floor, brought into the room's frame by
    /// `transform.inverse`) is a candidate when it lies within `maximumAngleDegrees` of the wall either way round,
    /// its midpoint within `maximumDistance` of the wall's line, and its projection overlaps the wall by at least
    /// `minimumOverlap`; the longest overlap wins and `slide` is its midpoint's signed distance. The wall keeps its
    /// own direction, since a short segment seen above furniture gives a poor one. An entry of `previous` within
    /// `hold` of the new slide is kept as it was.
    public static func snap(
        room: Room, transform: AlignmentTransform, detected: [DetectedWall], previous: [SnappedWall] = []
    ) -> [SnappedWall] {
        let inverse = transform.inverse
        let segments = detected.map { inverse.apply($0.segment) }.filter { $0.length > 1e-9 }
        let sineLimit = sin(maximumAngleDegrees * .pi / 180)
        return room.walls.map { wall in
            let length = wall.length
            guard length > 1e-9 else { return SnappedWall(wallID: wall.id, slide: 0, snapped: false) }
            let direction = wall.segment.direction
            let inward = wall.inwardNormal
            var best: (overlap: Double, slide: Double)?
            for segment in segments {
                guard abs(segment.direction.cross(direction)) <= sineLimit else { continue }
                let distance = (segment.midpoint - wall.start).dot(inward)
                guard abs(distance) <= maximumDistance else { continue }
                let a = (segment.a - wall.start).dot(direction)
                let b = (segment.b - wall.start).dot(direction)
                let overlap = min(max(a, b), length) - max(min(a, b), 0)
                guard overlap >= minimumOverlap - 1e-9 else { continue }
                if best.map({ overlap > $0.overlap }) ?? true { best = (overlap, distance) }
            }
            guard let best else { return SnappedWall(wallID: wall.id, slide: 0, snapped: false) }
            if let held = previous.first(where: { $0.wallID == wall.id }), held.snapped,
                abs(held.slide - best.slide) <= hold
            {
                return held
            }
            return SnappedWall(wallID: wall.id, slide: best.slide, snapped: true)
        }
    }

    /// Each wall's line slid by its `slide` plus `depth` toward the inside, its ends where it meets its neighbors'
    /// lines, so the paint meets itself in the corners; a neighbor within `parallelDegrees` of parallel, or an end
    /// that would move more than `maximumEndMove`, leaves the plan's end projected onto the line. A wall `walls` does
    /// not name is not slid. One panel per wall of the room, in wall order.
    public static func panels(_ walls: [SnappedWall], room: Room, depth: Double) -> [WallPanel] {
        let count = room.walls.count
        guard count > 0 else { return [] }
        let lines: [(origin: Vec2, direction: Vec2, snapped: Bool)] = room.walls.map { wall in
            let snap = walls.first { $0.wallID == wall.id }
            let offset = (snap?.slide ?? 0) + depth
            return (wall.start + wall.inwardNormal * offset, wall.segment.direction, snap?.snapped ?? false)
        }
        let sineLimit = sin(parallelDegrees * .pi / 180)
        /// Where line `index` meets line `other`, as meters along line `index`; nil when they are nearly parallel.
        func meeting(_ index: Int, _ other: Int) -> Double? {
            let line = lines[index]
            let neighbor = lines[other]
            let denominator = line.direction.cross(neighbor.direction)
            guard abs(denominator) >= sineLimit else { return nil }
            return (neighbor.origin - line.origin).cross(neighbor.direction) / denominator
        }
        return room.walls.indices.map { index in
            let wall = room.walls[index]
            let length = wall.length
            var low = 0.0
            var high = length
            if count > 1 {
                if let start = meeting(index, (index + count - 1) % count), abs(start) <= maximumEndMove {
                    low = start
                }
                if let end = meeting(index, (index + 1) % count), abs(end - length) <= maximumEndMove { high = end }
            }
            if high <= low {
                low = 0
                high = length
            }
            let line = lines[index]
            return WallPanel(
                wallID: wall.id, origin: line.origin, direction: line.direction, along: low...high,
                snapped: line.snapped)
        }
    }
}
