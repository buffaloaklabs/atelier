import Foundation

/// Every door, closet door and passage has open floor in front of it: the clear depth straight into the room across
/// the opening's width is ideally at least 1.22 m and scores 0 at 0.76 m, the depth `doorApproachClear` already
/// requires.
///
/// The depth is the sweep of the opening's segment along the wall's inward normal (`RuleContext.clearDistance`), so it
/// stops at the first wall, floor-blocking fixed feature or floor item (not a rug) that reaches into the strip in front
/// of the opening by more than the sweep's end inset; something hard beside the opening is `doorwayUncrowded`'s to
/// judge. Walls count: a door that faces a wall closer than the ideal is marked down in every layout of that room, as
/// the room is, which changes no ranking. The finding names the floor items that stand at the reading's depth, if
/// any. A layout with no floor item is not judged, since nothing in it limits the depth. The overlay draws, for an opening short of the ideal, the floor it should leave clear.
///
/// Readings chosen here: ADA 404.2.4.1 asks for 48 in on a door's push side and 60 in on its pull side; the smaller is
/// the ideal for every opening, swing or not, and the acceptable limit is `doorApproachDepth`, so the rule only grades
/// the floor beyond what the hard rule keeps clear.
public struct DoorClearDepthRule: DesignRule {
    public let id: RuleID = "doorClearDepth"
    public let name = "Room to move at doors"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "Coming through a door, a person needs floor ahead to step into, turn and close the door behind them, more "
        + "than the bare approach a door needs to open."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let room = context.room
        let openings = room.openings.filter { $0.isWalkable(maximumSill: constants.walkableSillMaximum) }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item stands on the floor.")] }
        let findings = openings.compactMap { opening -> RuleFinding? in
            guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { return nil }
            let depth = context.clearDistance(from: span, direction: inward, ignoring: [])
            let measurement = RuleMeasurement(
                key: "clearDepth", name: "clear depth in front of \(opening.id)", value: depth, unit: .meters,
                ideal: constants.doorClearDepthIdeal, acceptable: constants.doorClearDepthAcceptable)
            let limiting = Self.items(at: depth, before: span, inward: inward, context: context)
            let by = limiting.isEmpty ? "" : " to \(limiting.map(\.name).joined(separator: ", "))"
            let wanted = constants.doorClearDepthIdeal.lowerBound
            let overlays =
                context.buildsDetail && depth < wanted
                ? [
                    Overlay(
                        .shape(
                            ConvexShape(vertices: [span.a, span.b, span.b + inward * wanted, span.a + inward * wanted])),
                        kind: .measurement)
                ] : []
            return scored(
                "In front of \(opening.id): \(measurement.described) clear into the room\(by).",
                itemIDs: limiting.map(\.id), openingIDs: [opening.id], measurements: [measurement], overlays: overlays)
        }
        return findings.isEmpty ? [notApplicable("The room has no door, closet door or passage.")] : findings
    }

    /// The floor items that end the sweep: those whose footprint, clipped to the strip across `span`, begins within 2 cm
    /// of `depth`, sorted by ID; none when a wall or floor-blocking feature ends it, so an item the sweep passed over
    /// beside the strip is never named (fix round 1 of Task 6b).
    static func items(at depth: Double, before span: Segment, inward: Vec2, context: RuleContext) -> [PlacedItem] {
        guard depth.isFinite else { return [] }
        let room = context.wallDistance(from: span, direction: inward, includingFeatures: true)
        guard room > depth + 1e-6 else { return [] }
        let reach = depth + 0.02
        let strip = ConvexShape(vertices: [span.a, span.b, span.b + inward * reach, span.a + inward * reach])
        return context.floorItems.filter { item in
            let shared = Polygon(vertices: item.footprint.corners).clipped(to: strip)
            guard shared.vertices.count >= 3, shared.area > 1e-9 else { return false }
            let begins = shared.vertices.map { ($0 - span.a).dot(inward) }.min() ?? .infinity
            return begins >= depth - 0.02
        }
        .sorted { $0.id < $1.id }
    }
}

extension DoorClearDepthRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearDepth", unit: .meters, ideal: c.doorClearDepthIdeal, acceptable: c.doorClearDepthAcceptable,
                constants: ["doorClearDepthIdeal", "doorClearDepthAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["doorClearDepthIdeal", "doorClearDepthAcceptable"] + ContextConstants.sweeps + ContextConstants.entries
    }
}
