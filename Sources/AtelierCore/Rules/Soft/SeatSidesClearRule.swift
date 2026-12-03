import Foundation

/// A lounge seat's sides keep clear of tables: beside each side edge of a sofa, loveseat, sectional or armchair, the
/// clear floor to a coffee, console or dining table is ideally at least 0.38 m (15″, room to sidestep past) and scores
/// 0 at contact.
///
/// Each side is read in the band straight out from its edge, as deep as the ideal (`EdgeBand`): a table standing in it is
/// clipped to it, the gap is how far out the clipped part begins, and the table counts by how much of the side's length
/// it runs along, fully from `edgeOverlapRamp` (0.10 m): the side's score is `1 − share × (1 − score)`. So a table
/// sliding past the seat's front or back corner into the band has no step, and one standing ahead of the seat's front,
/// which `coffeeTableGap` and `frontIsOpen` judge, is not beside it. Side tables and nightstands, which belong beside a
/// seat, are not read; neither is anything else, such as another seat or a wall. A seat's finding scores its worst side
/// and table and names that table in its message and measurement; its `itemIDs` hold the seat alone, so the finding is
/// the same finding whichever table is nearest. A seat with no table beside it scores 1, so every seat has a finding
/// whatever moves.
///
/// Readings chosen here: the band rather than a sweep, so a table's corner entering it does not step; contact, not the
/// ideal, is where it scores 0, since a gap of a few inches is awkward but a table butted against the arm closes
/// the side. The overlay draws, for a seat scoring under 1, the gap to the table.
public struct SeatSidesClearRule: DesignRule {
    public let id: RuleID = "seatSidesClear"
    public let name = "Seat sides clear of tables"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A chair or sofa with a coffee, console or dining table butted against its side is hard to get into from that "
        + "side and reads as crowded; a side table belongs there, a larger table does not."

    public init() {}

    static let seatKinds: Set<FurnitureKind> = [.sofa, .loveseat, .sectional, .armchair]
    static let tableKinds: Set<FurnitureKind> = [.coffeeTable, .consoleTable, .diningTable]

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let seats = context.layout.items.filter { $0.mount == .floor && Self.seatKinds.contains($0.kind) }
        guard !seats.isEmpty else { return [notApplicable("No sofa, loveseat, sectional or armchair.")] }
        let tables = context.layout.items.filter { $0.mount == .floor && Self.tableKinds.contains($0.kind) }
        guard !tables.isEmpty else { return [notApplicable("No coffee, console or dining table.")] }
        let depth = constants.seatSideTableGapIdeal.lowerBound
        return seats.map { seat in
            let box = seat.footprint
            var worst:
                (
                    score: Double, side: String, table: PlacedItem, band: EdgeBand, share: Double, edge: Segment,
                    outward: Vec2
                )?
            for (side, edge, outward) in [("left", box.leftEdge, -box.right), ("right", box.rightEdge, box.right)] {
                for table in tables where table.id != seat.id {
                    guard
                        let band = EdgeBand.reading(
                            of: Polygon(vertices: table.footprint.corners), beyond: edge, outward: outward,
                            depth: depth)
                    else { continue }
                    let share = EdgeBand.share(band.length, ramp: constants.edgeOverlapRamp)
                    let plain = SoftScore.score(
                        band.gap, ideal: constants.seatSideTableGapIdeal,
                        acceptable: constants.seatSideTableGapAcceptable)
                    let score = 1 - share * (1 - plain)
                    if worst == nil || score < worst!.score - 1e-12 {
                        worst = (score, side, table, band, share, edge, outward)
                    }
                }
            }
            guard let worst else {
                return finding(.pass, "\(seat.name) has no table beside its sides.", itemIDs: [seat.id], score: 1)
            }
            let score = (worst.score * 1e9).rounded() / 1e9
            var measurements = [
                RuleMeasurement(
                    key: "sideGap", name: "clear beside the \(worst.side) side of \(seat.id) to \(worst.table.id)",
                    value: worst.band.gap, unit: .meters, ideal: constants.seatSideTableGapIdeal,
                    acceptable: constants.seatSideTableGapAcceptable)
            ]
            if worst.share < 1 - 1e-9 {
                measurements.append(
                    RuleMeasurement(
                        key: "sideShare", name: "share of the side \(worst.table.id) runs along", value: worst.share,
                        unit: .ratio))
            }
            var overlays: [Overlay] = []
            if context.buildsDetail, score < 1 {
                let along = (worst.edge.b - worst.edge.a).normalized
                let start = worst.edge.a + along * ((worst.band.low + worst.band.high) / 2)
                overlays.append(
                    Overlay(.segment(Segment(a: start, b: start + worst.outward * worst.band.gap)), kind: .measurement))
            }
            return finding(
                score > 0 ? .pass : .fail,
                "\(seat.name): its \(worst.side) side is \(measurements[0].described) from \(worst.table.name).",
                itemIDs: [seat.id], measurements: measurements, score: score, overlays: overlays)
        }
    }
}

extension SeatSidesClearRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "sideGap", unit: .meters, ideal: c.seatSideTableGapIdeal, acceptable: c.seatSideTableGapAcceptable,
                constants: ["seatSideTableGapIdeal", "seatSideTableGapAcceptable"]),
            RuleThreshold(key: "sideShare", unit: .ratio, constants: ["edgeOverlapRamp"]),
        ]
    }

    public var constantsRead: [String] {
        ["seatSideTableGapIdeal", "seatSideTableGapAcceptable", "edgeOverlapRamp"]
    }
}
