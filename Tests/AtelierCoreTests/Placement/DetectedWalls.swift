import Foundation

@testable import AtelierCore

/// Made-up detected walls: what a headset might see of a fixture room placed on the floor by `truth`.
enum DetectedWalls {
    struct Noise {
        /// Each piece moves by up to this many meters, in a random direction.
        var meters: Double
        /// Each piece turns about its middle by up to this many degrees either way.
        var degrees: Double

        static let none = Noise(meters: 0, degrees: 0)
    }

    /// Each plan wall, cut at the spans of openings that reach the floor when `gapsAtDoors`, with a `hidden` fraction
    /// removed in random chunks (one per meter of wall or part of one), each piece moved and turned by up to `noise`,
    /// mapped through `truth`; plus false segments parallel to the named walls, `inset` inside them, centered on them and
    /// `length` long; plus `clutter` short random segments (0.3 to 1.2 m) inside the room. All drawn from `seed`.
    static func seen(
        _ room: Room, through truth: AlignmentTransform, noise: Noise = .none, hidden: Double = 0,
        gapsAtDoors: Bool = true, falseFronts: [(wallID: String, inset: Double, length: Double)] = [],
        clutter: Int = 0, seed: UInt64 = 1
    ) -> [DetectedWall] {
        var random = SeededGenerator(seed: seed)
        var pieces: [Segment] = []
        for wall in room.walls {
            let length = wall.length
            var spans: [ClosedRange<Double>] = [0...length]
            if gapsAtDoors {
                for opening in room.openings where opening.wallID == wall.id && opening.reachesFloor() {
                    spans = cut(spans, opening.offset...(opening.offset + opening.width))
                }
            }
            if hidden > 0 {
                let cells = max(1, Int(length.rounded(.up)))
                let cell = length / Double(cells)
                for index in 0..<cells {
                    let removed = hidden * cell
                    let start = Double(index) * cell + random.uniform(0...(cell - removed))
                    spans = cut(spans, start...(start + removed))
                }
            }
            for span in spans where span.upperBound - span.lowerBound >= 0.05 {
                pieces.append(
                    Segment(a: wall.segment.point(at: span.lowerBound), b: wall.segment.point(at: span.upperBound)))
            }
        }
        var seen: [Segment] = pieces.map { piece in
            let turn = random.uniform(-noise.degrees...noise.degrees)
            let heading = random.uniform(0...360)
            let shift = Vec2(x: 0, z: random.uniform(0...noise.meters)).rotated(byDegrees: heading)
            let middle = piece.midpoint
            let a = (piece.a - middle).rotated(byDegrees: turn) + middle + shift
            let b = (piece.b - middle).rotated(byDegrees: turn) + middle + shift
            return Segment(a: a, b: b)
        }
        for front in falseFronts {
            guard let wall = room.wall(front.wallID) else { continue }
            let middle = wall.segment.midpoint + wall.inwardNormal * front.inset
            let half = wall.segment.direction * (front.length / 2)
            seen.append(Segment(a: middle - half, b: middle + half))
        }
        let polygon = room.outlinePolygon
        let box = polygon.boundingBox
        var placed = 0
        while placed < clutter {
            let middle = Vec2(x: random.uniform(box.min.x...box.max.x), z: random.uniform(box.min.z...box.max.z))
            guard polygon.contains(middle) else { continue }
            let half = Vec2(x: 0, z: random.uniform(0.3...1.2) / 2).rotated(byDegrees: random.uniform(0...360))
            seen.append(Segment(a: middle - half, b: middle + half))
            placed += 1
        }
        return seen.map { DetectedWall(segment: truth.apply($0)) }
    }

    /// `spans` with `removed` taken out.
    static func cut(_ spans: [ClosedRange<Double>], _ removed: ClosedRange<Double>) -> [ClosedRange<Double>] {
        spans.flatMap { span -> [ClosedRange<Double>] in
            guard removed.lowerBound < span.upperBound, removed.upperBound > span.lowerBound else { return [span] }
            var kept: [ClosedRange<Double>] = []
            if removed.lowerBound > span.lowerBound { kept.append(span.lowerBound...removed.lowerBound) }
            if removed.upperBound < span.upperBound { kept.append(removed.upperBound...span.upperBound) }
            return kept
        }
    }
}
