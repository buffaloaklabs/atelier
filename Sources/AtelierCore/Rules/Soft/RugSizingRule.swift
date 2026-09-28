import Foundation

/// A rug is sized to what stands on it, and leaves a border of bare floor to the walls.
///
/// A rug under a dining table (its center on the rug) runs 0.61 m past the table on every side. A rug under a bed
/// runs 0.45 m past the bed's sides, measured at the middle and the foot of each side. Otherwise the rug belongs to
/// seating: the lounge seats of its zone, or, without a zone, the lounge seats on it. It runs at least 0.15 m under
/// each seat's front edge and 0.15 m past each end of a sofa. Every rug keeps at least 0.25 m of bare floor to the
/// nearest wall or built-in; a room-size rug (every side within 0.90 m of a wall) keeps at most 0.60 m. A rug under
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
            let worst = measurements.min { score($0) < score($1) }
            let failing = worst.map { score($0) == 0 } ?? false
            return scored(
                "\(rug.name): \(worst.map { "\($0.name) is \($0.described)" } ?? "sized to its furniture").",
                itemIDs: [rug.id] + subjects, measurements: measurements,
                overlays: failing ? [Overlay(.shape(shape), kind: .violation)] : [])
        }
        return findings.isEmpty ? [notApplicable("No rug under a table, bed or seating.")] : findings
    }

    private func score(_ measurement: RuleMeasurement) -> Double {
        guard let ideal = measurement.ideal, let acceptable = measurement.acceptable else { return 1 }
        return SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable)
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
                        name: "past \(table.id) on every side", value: past, unit: .meters,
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
                        name: "past the sides of \(bed.id)", value: past, unit: .meters,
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
                    name: "under the front of \(seat.id)", value: under.min() ?? 0, unit: .meters,
                    ideal: constants.rugUnderSeatIdeal, acceptable: constants.rugUnderSeatAcceptable))
            guard seat.kind.isSofa else { continue }
            for (end, corner, direction) in [
                ("left", box.frontEdge.a, -box.right), ("right", box.frontEdge.b, box.right),
            ] {
                measurements.append(
                    RuleMeasurement(
                        name: "past the \(end) end of \(seat.id)",
                        value: extent(of: shape, from: corner, along: direction),
                        unit: .meters, ideal: constants.rugPastSofaIdeal, acceptable: constants.rugPastSofaAcceptable))
            }
        }
        return (seats.map(\.id), measurements)
    }

    /// The bare floor from each side of the rug to the nearest wall or floor-blocking feature.
    private func border(of rug: PlacedItem, in context: RuleContext) -> [RuleMeasurement] {
        let constants = context.constants
        let box = rug.footprint
        let gaps = [
            (box.frontEdge, box.forward), (box.backEdge, -box.forward), (box.leftEdge, -box.right),
            (box.rightEdge, box.right),
        ].map { context.wallDistance(from: $0.0, direction: $0.1, includingFeatures: true) }
        guard let nearest = gaps.min(), let farthest = gaps.max() else { return [] }
        var measurements = [
            RuleMeasurement(
                name: "bare floor to the nearest wall", value: nearest, unit: .meters, ideal: constants.rugBorderIdeal,
                acceptable: constants.rugBorderAcceptable)
        ]
        if farthest <= constants.roomRugReach {
            measurements.append(
                RuleMeasurement(
                    name: "widest bare-floor border", value: farthest, unit: .meters,
                    ideal: constants.roomRugBorderIdeal, acceptable: constants.roomRugBorderAcceptable))
        }
        return measurements
    }
}

/// How far `shape` reaches from `point` along the unit `direction`: the distance to its boundary when the point is on
/// it, or minus the distance to it when the point is off it.
private func extent(of shape: ConvexShape, from point: Vec2, along direction: Vec2) -> Double {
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
