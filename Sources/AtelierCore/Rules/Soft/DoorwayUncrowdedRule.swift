import Foundation

/// Nothing crowds a doorway from the side: along the wall of each door, closet door and passage, the nearest floor
/// item standing within `doorApproachDepth` of that wall is at least 0.46 m from each edge of the opening, and scores 0
/// at 0.15 m.
///
/// An item stands beside the opening when some of its footprint lies in the band along the wall, as long as the wall and
/// `doorApproachDepth` deep, and no partition divides that band between the two; its distance is measured along the wall, from the opening's edge to the nearest point of
/// that part. An item reaching in front of the opening reads 0 on the side it reaches from (`doorApproachClear`, a hard
/// rule, judges it too). A rug is not counted, nor anything not on the floor. A side with no item beside it is not
/// measured, so the room's own corners never mark a layout down, and an opening with nothing beside it has no finding;
/// with nothing beside any opening the rule does not apply. The overlay draws, for each side short of the ideal, the
/// floor it should leave clear.
public struct DoorwayUncrowdedRule: DesignRule {
    public let id: RuleID = "doorwayUncrowded"
    public let name = "Doorways uncrowded"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "Furniture pressed up beside a doorway crowds the way in: a person needs room at the door's side to open it and "
        + "step through."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let room = context.room
        let openings = room.openings.filter { $0.isWalkable(maximumSill: constants.walkableSillMaximum) }
        let findings = openings.compactMap { opening -> RuleFinding? in
            guard let wall = room.wall(opening.wallID), let span = opening.segment(in: room) else { return nil }
            let line = wall.segment
            let along = line.direction
            let start = min((span.a - line.a).dot(along), (span.b - line.a).dot(along))
            let end = max((span.a - line.a).dot(along), (span.b - line.a).dot(along))
            let inward = wall.inwardNormal * constants.doorApproachDepth
            func band(from low: Double, to high: Double) -> ConvexShape {
                let (a, b) = (line.a + along * low, line.a + along * high)
                return ConvexShape(vertices: [a, b, b + inward, a + inward])
            }
            let whole = ConvexShape(vertices: [line.a, line.b, line.b + inward, line.a + inward])
            var before: (gap: Double, item: PlacedItem)?
            var after: (gap: Double, item: PlacedItem)?
            for item in context.floorItems {
                let part = Polygon(vertices: item.footprint.corners).clipped(to: whole)
                guard part.vertices.count >= 3, part.area > 1e-9 else { continue }
                let positions = part.vertices.map { ($0 - line.a).dot(along) }
                guard let low = positions.min(), let high = positions.max() else { continue }
                // Where a partition divides the band between the opening and the item, only the opening's side is
                // beside it (decision 1771).
                let run = band(from: min(low, start), to: max(high, end))
                if let near = context.outline.clipped(to: run).part(reachedFrom: span, along: run),
                    !near.overlaps(item.footprint.shape)
                {
                    continue
                }
                if low < start - 1e-9 {
                    let gap = max(0, start - high)
                    if before.map({ Self.nearer(gap, item, than: $0) }) ?? true { before = (gap, item) }
                }
                if high > end + 1e-9 {
                    let gap = max(0, low - end)
                    if after.map({ Self.nearer(gap, item, than: $0) }) ?? true { after = (gap, item) }
                }
            }
            // Each side measured: its gap, the item, and the edge of the opening it is measured from, with the
            // direction along the wall away from the opening.
            let sides =
                (before.map { [(gap: $0.gap, item: $0.item, edge: start, away: -1.0)] } ?? [])
                + (after.map { [(gap: $0.gap, item: $0.item, edge: end, away: 1.0)] } ?? [])
            let measurements = sides.map { side in
                RuleMeasurement(
                    key: "clearBeside", name: "clear along \(wall.id) from \(opening.id) to \(side.item.id)",
                    value: side.gap, unit: .meters, ideal: constants.doorwayClearIdeal,
                    acceptable: constants.doorwayClearAcceptable)
            }
            guard !measurements.isEmpty else { return nil }
            let phrases = zip(sides, measurements).map { side, measurement in
                "\(side.item.name) stands \(measurement.described) along the wall"
            }
            // Each side short of the ideal draws the floor it should leave clear: the ideal run along the wall from
            // the opening's edge, as deep as the approach.
            let wanted = constants.doorwayClearIdeal.lowerBound
            let overlays = sides.filter { context.buildsDetail && $0.gap < wanted }.map { side in
                let near = line.a + along * side.edge
                let far = near + along * (side.away * wanted)
                return Overlay(
                    .shape(ConvexShape(vertices: [near, far, far + inward, near + inward])), kind: .measurement)
            }
            return scored(
                "Beside \(opening.id): " + phrases.joined(separator: "; ") + ".",
                itemIDs: sides.map(\.item.id), openingIDs: [opening.id], measurements: measurements,
                overlays: overlays)
        }
        return findings.isEmpty
            ? [notApplicable("Nothing stands beside a door, closet door or passage.")] : findings
    }
}

extension DoorwayUncrowdedRule {
    /// Whether `item` at `gap` is nearer the opening than `other`: a smaller gap, or within 1e-9 m the lower item ID, so
    /// the finding does not depend on the order of the layout's items.
    static func nearer(_ gap: Double, _ item: PlacedItem, than other: (gap: Double, item: PlacedItem)) -> Bool {
        gap < other.gap - 1e-9 || (abs(gap - other.gap) <= 1e-9 && item.id < other.item.id)
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearBeside", unit: .meters, ideal: c.doorwayClearIdeal, acceptable: c.doorwayClearAcceptable,
                constants: ["doorwayClearIdeal", "doorwayClearAcceptable", "doorApproachDepth"])
        ]
    }

    public var constantsRead: [String] {
        ["doorwayClearIdeal", "doorwayClearAcceptable", "doorApproachDepth"] + ContextConstants.entries
    }
}
