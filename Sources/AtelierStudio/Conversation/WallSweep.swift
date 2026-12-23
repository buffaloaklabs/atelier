import AtelierCore
import Foundation

/// How far a footprint slides along a direction before it meets a wall (decision 1206): the first wall whose segment,
/// not its endless line, the moving footprint touches, so a move stops at the wall's inner face and never passes it.
enum WallSweep {
    /// Where a sweep stops: the distance slid, in meters, and the wall met.
    struct Contact: Sendable, Equatable {
        var distance: Double
        var wallID: String
    }

    /// The first of `walls` the footprint `box` meets sliding along the unit vector `unit`, at the least distance; `nil`
    /// when it meets none. Only a wall the slide runs into from the room's side counts (its inward normal against
    /// `unit`), so a wall the footprint runs along or away from never stops it. Contact is a corner of the footprint
    /// reaching the wall's segment, or an end of the segment reaching an edge of the footprint, as at a reentrant
    /// corner. A contact up to `tolerance` behind its start counts and stops the sweep at 0, so a footprint reaching up
    /// to `RuleConstants.containmentTolerance` past a wall, as a valid layout may hold it, stands against that wall.
    /// Of walls met at the same distance, the earlier in the room's order is named.
    static func contact(of box: OrientedBox, along unit: Vec2, walls: [Wall], tolerance: Double) -> Contact? {
        let corners = box.corners
        let edges = corners.indices.map { (corners[$0], corners[($0 + 1) % corners.count]) }
        var best: Contact?
        for wall in walls where wall.length > 1e-9 && unit.dot(wall.inwardNormal) < -1e-9 {
            var nearest: Double?
            for corner in corners {
                if let t = ray(from: corner, along: unit, hits: wall.start, wall.end, tolerance: tolerance) {
                    nearest = min(nearest ?? t, t)
                }
            }
            for end in [wall.start, wall.end] {
                for (a, b) in edges {
                    if let t = ray(from: end, along: -unit, hits: a, b, tolerance: tolerance) {
                        nearest = min(nearest ?? t, t)
                    }
                }
            }
            guard let distance = nearest else { continue }
            if best.map({ distance < $0.distance - 1e-9 }) ?? true {
                best = Contact(distance: distance, wallID: wall.id)
            }
        }
        return best
    }

    /// The first of `features` the footprint `box` meets, as `contact(of:along:walls:tolerance:)` meets a wall: each side
    /// of a feature is a wall whose inside is the floor beside it. A footprint sliding along a side, touching it, does
    /// not meet the feature.
    static func contact(of box: OrientedBox, along unit: Vec2, features: [FixedFeature], tolerance: Double) -> Contact?
    {
        // Its corners run counterclockwise from above, as a room's outline does, so a side from each corner back to the
        // one before faces out. The sides stop just short of the corners.
        let sides = features.flatMap { feature in
            let corners = feature.footprint.corners
            return corners.indices.map { index in
                let (start, end) = (corners[(index + 1) % corners.count], corners[index])
                let inset = (end - start).normalized * 1e-6
                return Wall(id: feature.id, start: start + inset, end: end - inset, height: feature.height)
            }
        }
        return contact(of: box, along: unit, walls: sides, tolerance: tolerance)
    }

    /// How far along `unit` from `point` the ray meets the segment from `a` to `b`, at least 0; `nil` when it misses it,
    /// runs parallel to it, or meets it more than `tolerance` behind `point`.
    private static func ray(from point: Vec2, along unit: Vec2, hits a: Vec2, _ b: Vec2, tolerance: Double) -> Double? {
        let span = b - a
        let denominator = unit.cross(span)
        guard abs(denominator) > 1e-12 else { return nil }
        let offset = a - point
        let t = offset.cross(span) / denominator
        let s = offset.cross(unit) / denominator
        guard t >= -tolerance - 1e-9, s >= -1e-9, s <= 1 + 1e-9 else { return nil }
        return max(0, t)
    }
}
