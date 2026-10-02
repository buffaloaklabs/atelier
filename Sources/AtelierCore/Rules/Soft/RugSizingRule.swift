import Foundation

/// A rug is sized to what stands on it, and leaves a border of bare floor to the walls.
///
/// A rug under a dining table (its center on the rug) runs 0.61 m past the table on every side. A rug under a bed
/// runs 0.45 m past the bed's sides, measured at the middle and the foot of each side. Otherwise the rug belongs to
/// seating: the lounge seats of its zone, or, without a zone, the lounge seats on it. It runs at least 0.15 m under
/// each seat's front edge and 0.15 m past each end of a sofa. Every rug keeps at least 0.25 m of bare floor to the
/// nearest wall (swept straight out from each side) or floor-blocking feature (the shortest gap, 0 when the rug runs
/// into it); a room-size rug (every side within 0.90 m of a wall or built-in) keeps at most 0.60 m on its widest side,
/// a reading that fades out linearly as the widest side goes from 0.90 m to 1.00 m (`roomRugReachRamp`), where it no
/// longer applies: the rug's widest-border score is `1 − share × (1 − score)`, `share` falling from 1 to 0 over the
/// ramp and reported as `roomRugShare` while it is between, so the rule has no step at the reach. A rug under
/// nothing is not judged. The finding scores the rug's worst measurement.
public struct RugSizingRule: DesignRule {
    public let id: RuleID = "rugSizing"
    public let name = "Rug sizing"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "A rug too small for its furniture floats like a bath mat; it should anchor the grouping, with the furniture's "
        + "front legs on it and a frame of floor around it."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let rugs = context.layout.items.filter { $0.kind == .rug && $0.mount == .floor }
        let findings = rugs.compactMap { rug -> RuleFinding? in
            let shape = rug.footprint.shape
            guard let (subjects, sizing) = sizing(of: rug, shape: shape, in: context) else { return nil }
            let measurements = sizing + border(of: rug, in: context)
            let share = measurements.first { $0.key == "roomRugShare" }?.value ?? 1
            let worst = measurements.min { score($0, share) < score($1, share) }
            let value = measurements.map { score($0, share) }.min() ?? 1
            return finding(
                value > 0 ? .pass : .fail,
                "\(rug.name): \(worst.map { "\($0.name) is \($0.described)" } ?? "sized to its furniture").",
                itemIDs: [rug.id] + subjects, measurements: measurements, score: value,
                overlays: value == 0 && context.buildsDetail ? [Overlay(.shape(shape), kind: .violation)] : [])
        }
        return findings.isEmpty ? [notApplicable("No rug under a table, bed or seating.")] : findings
    }

    /// A measurement's score; the widest border of a room-size rug counts by `share`, the extent to which the rug is
    /// room-size (`roomRugShare`): its score is `1 − share × (1 − score)`.
    private func score(_ measurement: RuleMeasurement, _ share: Double) -> Double {
        guard measurement.value.isFinite else { return 0 }
        guard let ideal = measurement.ideal, let acceptable = measurement.acceptable else { return 1 }
        let plain = SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable)
        return measurement.key == "widestBorder" ? 1 - share * (1 - plain) : plain
    }

    /// What stands on the rug and how well the rug fits it, or `nil` for a rug under nothing.
    private func sizing(
        of rug: PlacedItem,
        shape: ConvexShape,
        in context: RuleContext
    ) -> (subjects: [String], measurements: [RuleMeasurement])? {
        let constants = context.constants
        let items = context.layout.items.filter { $0.mount == .floor && $0.id != rug.id }
        if let table = items.first(where: { $0.kind == .diningTable && shape.contains($0.position) }) {
            let box = table.footprint
            let sides = [
                (box.frontEdge, box.forward), (box.backEdge, -box.forward), (box.leftEdge, -box.right),
                (box.rightEdge, box.right),
            ]
            let past =
                sides.flatMap { edge, direction in
                    [edge.a, edge.b].map { extent(of: shape, from: $0, along: direction) }
                }.min() ?? 0
            return (
                [table.id],
                [
                    RuleMeasurement(
                        key: "pastDiningTable", name: "past \(table.id) on every side", value: past, unit: .meters,
                        ideal: constants.rugPastDiningTableIdeal, acceptable: constants.rugPastDiningTableAcceptable)
                ]
            )
        }
        if let bed = items.first(where: { $0.kind == .bed && shape.overlaps($0.footprint.shape) }) {
            let box = bed.footprint
            let points = [
                (box.leftEdge.midpoint, -box.right), (box.leftEdge.b, -box.right), (box.rightEdge.midpoint, box.right),
                (box.rightEdge.a, box.right),
            ]
            let past = points.map { extent(of: shape, from: $0.0, along: $0.1) }.min() ?? 0
            return (
                [bed.id],
                [
                    RuleMeasurement(
                        key: "pastBedSides", name: "past the sides of \(bed.id)", value: past, unit: .meters,
                        ideal: constants.rugPastBedIdeal, acceptable: constants.rugPastBedAcceptable)
                ]
            )
        }
        let seats: [PlacedItem]
        if let zoneID = rug.zoneID, let zone = context.layout.zone(zoneID) {
            seats = context.loungeSeats(in: zone)
        } else {
            seats = items.filter { $0.kind.isLoungeSeat && shape.overlaps($0.footprint.shape) }
        }
        guard !seats.isEmpty else { return nil }
        var measurements: [RuleMeasurement] = []
        for seat in seats {
            let box = seat.footprint
            let under = [box.frontEdge.a, box.frontEdge.b].map { extent(of: shape, from: $0, along: -box.forward) }
            measurements.append(
                RuleMeasurement(
                    key: "underSeat", name: "under the front of \(seat.id)", value: under.min() ?? 0, unit: .meters,
                    ideal: constants.rugUnderSeatIdeal, acceptable: constants.rugUnderSeatAcceptable))
            guard seat.kind.isSofa else { continue }
            for (end, corner, direction) in [
                ("left", box.frontEdge.a, -box.right), ("right", box.frontEdge.b, box.right),
            ] {
                measurements.append(
                    RuleMeasurement(
                        key: "pastSofaEnd", name: "past the \(end) end of \(seat.id)",
                        value: extent(of: shape, from: corner, along: direction),
                        unit: .meters, ideal: constants.rugPastSofaIdeal, acceptable: constants.rugPastSofaAcceptable))
            }
        }
        return (seats.map(\.id), measurements)
    }

    /// The bare floor from the rug to the nearest wall or floor-blocking feature, and for a room-size rug the widest side.
    ///
    /// Walls are read by sweeping each side of the rug straight out to the walls. A floor-blocking feature is read as the
    /// shortest gap between the rug's footprint and the feature's, 0 when the rug runs into it (fix round 1 of Task 6b):
    /// a sweep from a side that starts inside a feature passes through it, so a rug laid over a column read the wall
    /// beyond it square, and turned 0.1° read the column, a step from 0.80 m to 0.07 m under a turn the solver's wiggle
    /// demoted every such layout for. The widest side of a room-size rug is still swept to the first wall or floor-blocking
    /// feature; a rug that runs into a feature has no border, so its widest side does not decide its score.
    func border(of rug: PlacedItem, in context: RuleContext) -> [RuleMeasurement] {
        let constants = context.constants
        let box = rug.footprint
        let sides = [
            (box.frontEdge, box.forward), (box.backEdge, -box.forward), (box.leftEdge, -box.right),
            (box.rightEdge, box.right),
        ]
        let toWalls = sides.map { context.wallDistance(from: $0.0, direction: $0.1) }.min() ?? .infinity
        let features = context.room.fixedFeatures.filter(\.blocksFloor).map {
            box.shape.distance(to: $0.footprint.shape)
        }
        let nearest = min(toWalls, features.min() ?? .infinity)
        // The widest side of a room-size rug reads the bare floor it shows, to a built-in before the wall as well.
        guard
            let farthest = sides.map({ context.wallDistance(from: $0.0, direction: $0.1, includingFeatures: true) })
                .max()
        else { return [] }
        var measurements = [
            RuleMeasurement(
                key: "borderToWall", name: "bare floor to the nearest wall", value: nearest, unit: .meters,
                ideal: constants.rugBorderIdeal,
                acceptable: constants.rugBorderAcceptable)
        ]
        // How far the rug is room-size: fully with its widest side within `roomRugReach` of a wall, not at all from
        // `roomRugReachRamp` beyond it, linearly between (fix round 2 of Task 6b).
        let ramp = constants.roomRugReachRamp
        let share =
            ramp > 1e-9
            ? min(max((constants.roomRugReach + ramp - farthest) / ramp, 0), 1)
            : (farthest <= constants.roomRugReach ? 1 : 0)
        if share > 0 {
            measurements.append(
                RuleMeasurement(
                    key: "widestBorder", name: "widest bare-floor border", value: farthest, unit: .meters,
                    ideal: constants.roomRugBorderIdeal, acceptable: constants.roomRugBorderAcceptable))
            if share < 1 - 1e-9 {
                measurements.append(
                    RuleMeasurement(
                        key: "roomRugShare", name: "share of the room-size reading", value: share, unit: .ratio))
            }
        }
        return measurements
    }
}

/// How far `shape` reaches from `point` along the unit `direction`: the distance to its boundary when the point is on
/// it, or minus the distance to it when the point is off it.
func extent(of shape: ConvexShape, from point: Vec2, along direction: Vec2) -> Double {
    guard shape.contains(point) else {
        return -(shape.edges.map { $0.distance(to: point) }.min() ?? 0)
    }
    var exit = Double.infinity
    for edge in shape.edges {
        let span = edge.b - edge.a
        let denominator = direction.cross(span)
        guard abs(denominator) > 1e-12 else { continue }
        let offset = edge.a - point
        let t = offset.cross(span) / denominator
        let u = offset.cross(direction) / denominator
        if t >= -1e-9 && u >= -1e-9 && u <= 1 + 1e-9 { exit = min(exit, max(t, 0)) }
    }
    return exit.isFinite ? exit : 0
}

extension RugSizingRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "pastDiningTable", unit: .meters, ideal: c.rugPastDiningTableIdeal,
                acceptable: c.rugPastDiningTableAcceptable,
                constants: ["rugPastDiningTableIdeal", "rugPastDiningTableAcceptable"]),
            RuleThreshold(
                key: "pastBedSides", unit: .meters, ideal: c.rugPastBedIdeal, acceptable: c.rugPastBedAcceptable,
                constants: ["rugPastBedIdeal", "rugPastBedAcceptable"]),
            RuleThreshold(
                key: "underSeat", unit: .meters, ideal: c.rugUnderSeatIdeal, acceptable: c.rugUnderSeatAcceptable,
                constants: ["rugUnderSeatIdeal", "rugUnderSeatAcceptable"]),
            RuleThreshold(
                key: "pastSofaEnd", unit: .meters, ideal: c.rugPastSofaIdeal, acceptable: c.rugPastSofaAcceptable,
                constants: ["rugPastSofaIdeal", "rugPastSofaAcceptable"]),
            RuleThreshold(
                key: "borderToWall", unit: .meters, ideal: c.rugBorderIdeal, acceptable: c.rugBorderAcceptable,
                constants: ["rugBorderIdeal", "rugBorderAcceptable"]),
            RuleThreshold(
                key: "widestBorder", unit: .meters, ideal: c.roomRugBorderIdeal, acceptable: c.roomRugBorderAcceptable,
                constants: ["roomRugBorderIdeal", "roomRugBorderAcceptable", "roomRugReach", "roomRugReachRamp"]),
            RuleThreshold(key: "roomRugShare", unit: .ratio, constants: ["roomRugReach", "roomRugReachRamp"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "rugUnderSeatIdeal", "rugUnderSeatAcceptable", "rugPastSofaIdeal", "rugPastSofaAcceptable",
            "rugPastDiningTableIdeal", "rugPastDiningTableAcceptable", "rugPastBedIdeal", "rugPastBedAcceptable",
            "rugBorderIdeal", "rugBorderAcceptable", "roomRugBorderIdeal", "roomRugBorderAcceptable", "roomRugReach",
            "roomRugReachRamp",
        ] + ContextConstants.sweeps
    }
}
