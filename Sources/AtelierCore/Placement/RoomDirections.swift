import Foundation

/// The yaws an item may take in a room: each wall's direction and its perpendicular, either way, and the eight 45°
/// steps from the room's main direction. Repair turns items to these, a solver proposes only these, and "facing" in a
/// relation snaps to them, so all three read one set.
///
/// Yaw and facing relate as the coordinate frame says: yaw 0 faces +z and yaw 90 faces +x. A wall whose direction makes
/// the angle θ with +x (`atan2(z, x)`) gives the yaws 90 − θ, 180 − θ, 270 − θ and 360 − θ, normalized.
///
/// The wall directions, folded to a quarter turn, are grouped: walls within `mergeTolerance` of a neighbor's direction
/// are one group, whose direction is the mean of its walls' weighted by their lengths. Each group gives four yaws. The
/// **main direction** is the group with the most wall length (ruling of 2026-09-29 on the chunk B review's finding 3):
/// never one wall's direction, since in a room whose walls are a fraction of a degree apart the first wall would
/// otherwise stand for all of them. It is not `RuleContext.dominantWallDirection`, the length-weighted mean of every
/// wall that `alignment` reads: one odd wall pulls that mean off every other wall (in a room whose one 3 m wall runs at
/// 30° among 13.9 m of square walls, it lies 2.96° off the square walls), and eight 45° steps from it would each lie 3°
/// from a real direction.
public struct RoomDirections: Sendable, Equatable {
    /// Directions closer than this are one: 1°. Walls this close are one group, and of two candidate yaws this close
    /// the one kept is the one backed by more wall length, where a 45° step counts as backed by the main group's. 1° is a third of `alignment`'s 3° ideal
    /// (`RuleConstants.alignmentIdeal`), so merged directions are ones `alignment` cannot tell apart, and a captured
    /// room's walls, a fraction of a degree off each other, do not double the set. Source: interpretation (owner's
    /// decision of 2026-09-28 that rotations come from the room).
    public static let mergeTolerance = 1.0

    /// The widest a group of walls may span: twice `mergeTolerance`, 2°. Walls chained one after another within 1° of
    /// the last would otherwise make one group of an arc of short walls, whose mean lies far from its ends; with the cap,
    /// the arc falls into several groups and the square walls keep their own direction (ruling of 2026-09-29 on the M2
    /// fix-round re-review's N8). Source: interpretation.
    public static let maximumGroupSpread = 2 * mergeTolerance

    /// The largest turn `snapped(_:)` makes: 8°, `alignment`'s acceptable limit (the upper bound of
    /// `RuleConstants.alignmentAcceptable`). A turn under it is what `alignment`'s rationale calls a mistake ("a few
    /// degrees off looks like a mistake"), and snapping it is what a person tidying the plan would do; a turn beyond it
    /// already scores 0 there and is more often deliberate, such as a chair angled toward a corner, so it is left for a
    /// person. Source: interpretation (ruling of 2026-09-28 on the plan's revision, point 4).
    public static let snapTolerance = 8.0

    /// The allowed yaws, ascending in [0, 360).
    public let yaws: [Double]
    /// Each wall group's four square yaws (its direction's yaw plus every quarter turn), ascending in [0, 360), without
    /// the 45° steps from the main direction: a yaw an item takes when it stands square to some wall. Yaws within 1e-9°
    /// of each other are one.
    public let squareYaws: [Double]
    /// The main direction, in degrees in [0, 90): the main group's length-weighted direction, as an angle with +x
    /// (`atan2(z, x)`), modulo 90°.
    public let mainDirection: Double

    public init(_ room: Room) {
        let walls = room.walls.filter { $0.length > 1e-9 }
        let directions = walls.enumerated().map { index, wall -> (angle: Double, length: Double, order: Int) in
            let span = wall.end - wall.start
            return (Self.modulo90(atan2(span.z, span.x) * 180 / .pi), wall.length, index)
        }
        let clusters = Self.clusters(of: directions)
        // The main direction: the cluster with the most wall length; a tie goes to the cluster holding the earlier wall.
        let main = clusters.max { a, b in
            a.length < b.length - 1e-9 || (abs(a.length - b.length) <= 1e-9 && a.firstWall > b.firstWall)
        }
        let mainAngle = main?.angle ?? 0
        mainDirection = mainAngle

        // Each candidate yaw with the wall length that backs it: a cluster's four yaws by the cluster's length, and a
        // 45° step by the main cluster's. Clusters come first, in the order of their first wall, then the steps.
        var candidates: [(yaw: Double, backing: Double)] = []
        for cluster in clusters.sorted(by: { $0.firstWall < $1.firstWall }) {
            for quarter in 0..<4 {
                candidates.append((Self.clean(90 - cluster.angle + Double(quarter) * 90), cluster.length))
            }
        }
        var square: [Double] = []
        for yaw in candidates.map(\.yaw).sorted() where square.last.map({ yaw - $0 > 1e-9 }) ?? true {
            square.append(yaw)
        }
        squareYaws = square
        for step in 0..<8 {
            candidates.append((Self.clean(90 - mainAngle + Double(step) * 45), main?.length ?? 0))
        }
        // The best-backed candidate of each group within the merge tolerance survives; ties go to the earlier one.
        let order = candidates.indices.sorted { a, b in
            candidates[a].backing > candidates[b].backing + 1e-9
                || (abs(candidates[a].backing - candidates[b].backing) <= 1e-9 && a < b)
        }
        var kept: [Double] = []
        for index in order {
            let yaw = candidates[index].yaw
            if kept.allSatisfy({ Self.difference($0, yaw, period: 360) > Self.mergeTolerance + 1e-9 }) {
                kept.append(yaw)
            }
        }
        yaws = kept.sorted()
    }

    /// The wall directions, folded to a quarter turn, grouped: walls whose directions lie within `mergeTolerance` of a
    /// neighbor's, going round the quarter turn, are one group, up to a spread of `maximumGroupSpread`. Each group's angle is the mean of its walls' directions
    /// weighted by their lengths, so no one wall stands for the others.
    static func clusters(
        of directions: [(angle: Double, length: Double, order: Int)]
    ) -> [(angle: Double, length: Double, firstWall: Int)] {
        let sorted = directions.sorted { ($0.angle, $0.order) < ($1.angle, $1.order) }
        guard !sorted.isEmpty else { return [] }
        // Start the walk after the widest gap round the quarter turn, so no group is split where the turn wraps.
        var widest = (gap: -1.0, index: 0)
        for index in sorted.indices {
            let next = sorted[(index + 1) % sorted.count].angle
            var gap = next - sorted[index].angle
            if index == sorted.count - 1 { gap += 90 }
            if gap > widest.gap + 1e-12 { widest = (gap, (index + 1) % sorted.count) }
        }
        var groups: [[(angle: Double, length: Double, order: Int)]] = []
        var previous = -Double.infinity
        for step in 0..<sorted.count {
            var member = sorted[(widest.index + step) % sorted.count]
            // Unwrap past the end of the quarter turn so a group's angles stay continuous: every wall reached after
            // the walk passes the end of the sorted list lies a quarter turn on.
            if widest.index + step >= sorted.count { member.angle += 90 }
            // A new group starts at a gap wider than the merge tolerance, or where the group would span more than
            // `maximumGroupSpread`, so a chain of slightly turned walls cannot drag a group far from its first wall.
            if groups.isEmpty || member.angle - previous > mergeTolerance + 1e-9
                || member.angle - groups[groups.count - 1][0].angle > maximumGroupSpread + 1e-9
            {
                groups.append([member])
            } else {
                groups[groups.count - 1].append(member)
            }
            previous = member.angle
        }
        return groups.map { group in
            let length = group.reduce(0) { $0 + $1.length }
            let mean = group.reduce(0) { $0 + $1.angle * $1.length } / length
            return (modulo90(mean), length, group.map(\.order).min() ?? 0)
        }
    }

    /// The allowed yaw nearest `yaw` and the unsigned difference in degrees; a tie goes to the smaller yaw.
    public func nearest(to yaw: Double) -> (yaw: Double, difference: Double) {
        var best = (yaw: yaws.first ?? 0, difference: Double.infinity)
        for allowed in yaws {
            let difference = Self.difference(allowed, yaw, period: 360)
            if difference < best.difference - 1e-9 { best = (allowed, difference) }
        }
        return best
    }

    /// The nearest allowed yaw when `yaw` differs from it by more than 1e-9° and at most `snapTolerance`; otherwise
    /// `nil`, both for a yaw already allowed and for one turned further than a mistake.
    public func snapped(_ yaw: Double) -> Double? {
        let nearest = nearest(to: yaw)
        guard nearest.difference > 1e-9, nearest.difference <= Self.snapTolerance + 1e-9 else { return nil }
        return nearest.yaw
    }

    /// The allowed yaw nearest the bearing from `point` to `target`: what "facing" means in every relation.
    public func facing(from point: Vec2, toward target: Vec2) -> Double {
        nearest(to: yawDegrees(of: target - point)).yaw
    }

    /// The yaw whose facing is `wall.inwardNormal`: an item at this yaw has its back to the wall.
    public static func yaw(backTo wall: Wall) -> Double {
        clean(yawDegrees(of: wall.inwardNormal))
    }

    /// Whether `item` stands against `wall`: its back runs parallel to the wall (its yaw within `mergeTolerance` of
    /// `yaw(backTo: wall)`); both ends of its back edge lie within `constants.anchoredBackGapIdeal.upperBound` (0.08 m)
    /// of the wall's line and no more than `constants.containmentTolerance` past it; and the back edge projects inside
    /// the wall's segment.
    public static func isAgainst(_ item: PlacedItem, _ wall: Wall, constants: RuleConstants) -> Bool {
        guard wall.length > 1e-9,
            difference(item.yawDegrees, yaw(backTo: wall), period: 360) <= mergeTolerance + 1e-9
        else { return false }
        let back = item.footprint.backEdge
        let direction = wall.segment.direction
        let normal = wall.inwardNormal
        for end in [back.a, back.b] {
            let offset = end - wall.start
            let gap = offset.dot(normal)
            guard gap >= -constants.containmentTolerance - 1e-9,
                gap <= constants.anchoredBackGapIdeal.upperBound + 1e-9
            else { return false }
            let along = offset.dot(direction)
            guard along >= -1e-9, along <= wall.length + 1e-9 else { return false }
        }
        return true
    }

    /// The unsigned difference between two angles on a circle of `period` degrees.
    static func difference(_ a: Double, _ b: Double, period: Double) -> Double {
        var difference = (a - b).truncatingRemainder(dividingBy: period)
        if difference < 0 { difference += period }
        return min(difference, period - difference)
    }

    /// `degrees` moved into [0, 90).
    private static func modulo90(_ degrees: Double) -> Double {
        var result = degrees.truncatingRemainder(dividingBy: 90)
        if result < 0 { result += 90 }
        return result >= 90 - 1e-9 ? 0 : result
    }

    /// `degrees` normalized into [0, 360) and rounded to 1e-9°, so a square room's yaws come out as whole degrees and a
    /// yaw a hair under 360 reads 0.
    static func clean(_ degrees: Double) -> Double {
        let rounded = (Angle.normalized(degrees) * 1e9).rounded() / 1e9
        return rounded >= 360 ? 0 : rounded
    }
}
