import Foundation

/// Each accessed side of a bed has at least 0.76 m of clear floor beside it, and its foot at least 0.76 m.
///
/// A side's clearance has two tiers (decision 272): 0.76 m, Panero and Zelnik's room to make the bed, scores 1; 0.61 m,
/// the figure before, scores `twoTierKneeScore`; 0.46 m scores 0; linear between.
///
/// The accessed sides are the bed's access points: both long sides of a bed at least 1.3 m wide, the more open side
/// of a narrower one. A side is measured along the half of its length toward the foot, where a person gets in; the
/// head half is where nightstands belong. The finding scores the worst side.
///
/// A crib (decision 837) is judged on its one accessed side, its more open long side, read along the whole side, with
/// the bed's thresholds and no foot reading: it is reached over its rail from the middle of that side, and often stands
/// with its foot in a corner.
///
/// A bench at the bed's foot belongs with the bed (`FootBench`): the foot's clear floor is then measured past the
/// bench, from its far side, blended with the reading to the bench by how far the bench is at the foot, so a bench
/// moving into place at the foot has no step. A bed with no bench at its foot is read as before, byte for byte.
public struct BedSideAccessRule: DesignRule {
    public let id: RuleID = "bedSideAccess"
    public let name = "Bed side access"
    public let severity = Severity.soft(weight: 3)
    public let rationale = "Getting in and out of bed, and making it, needs room along each side used and at the foot."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let beds = context.layout.items.filter { ($0.kind == .bed || $0.kind == .crib) && $0.mount == .floor }
        guard !beds.isEmpty else { return [notApplicable("No bed.")] }
        return beds.map { bed in
            let box = bed.footprint
            let sides = context.accessPoints.filter { $0.itemID == bed.id }.map(\.side).sorted()
            var measurements = sides.compactMap { side -> RuleMeasurement? in
                let footHalf: Segment
                let direction: Vec2
                // A crib's side is read along its whole length, where its access point stands (decision 837).
                let whole = bed.kind == .crib
                switch side {
                case .left:
                    footHalf = whole ? box.leftEdge : box.leftFootHalf
                    direction = -box.right
                case .right:
                    footHalf = whole ? box.rightEdge : box.rightFootHalf
                    direction = box.right
                case .front, .back:
                    return nil
                }
                return RuleMeasurement(
                    key: "sideClearance", name: "clear beside the \(side.rawValue) side",
                    value: context.clearDistance(from: footHalf, direction: direction, ignoring: [bed.id]),
                    unit: .meters, ideal: constants.bedSideIdeal, acceptable: constants.bedSideAcceptable,
                    knee: Self.sideKnee(constants))
            }
            let direct = RuleMeasurement(
                key: "footClearance", name: "clear at the foot",
                value: context.clearDistance(from: box.frontEdge, direction: box.forward, ignoring: [bed.id]),
                unit: .meters, ideal: constants.bedFootIdeal, acceptable: constants.bedFootAcceptable)
            guard bed.kind == .bed else {
                // A crib is reached over its rail from its one accessed side, never at its foot (decision 837).
                let summary = measurements.map { "\($0.name) \($0.described)" }.joined(separator: "; ")
                return scored("\(bed.name): \(summary).", itemIDs: [bed.id], measurements: measurements)
            }
            guard let bench = FootBench.best(at: bed, among: context.floorItems, constants: constants) else {
                measurements.append(direct)
                let summary = measurements.map { "\($0.name) \($0.described)" }.joined(separator: "; ")
                return scored("\(bed.name): \(summary).", itemIDs: [bed.id], measurements: measurements)
            }
            return withBench(bed, bench, sides: measurements, direct: direct, context)
        }
    }

    /// The finding for `bed` with a bench at its foot: the foot's clear floor is also read past the bench, from the
    /// foot's line less the bench's reach, and the foot scores `share × past + (1 − share) × direct`, so the two
    /// readings fade into each other as the bench comes to the foot (`FootBench`). The direct reading is listed while
    /// the share is under 1.
    private func withBench(
        _ bed: PlacedItem, _ bench: FootBench.Reading, sides: [RuleMeasurement], direct: RuleMeasurement,
        _ context: RuleContext
    ) -> RuleFinding {
        let constants = context.constants
        let box = bed.footprint
        let beyond = context.clearDistance(
            from: box.frontEdge, direction: box.forward, ignoring: [bed.id, bench.bench.id])
        let past = RuleMeasurement(
            key: "footPastBench", name: "clear at the foot past \(bench.bench.id)", value: max(0, beyond - bench.reach),
            unit: .meters, ideal: constants.bedFootIdeal, acceptable: constants.bedFootAcceptable)
        func score(_ measurement: RuleMeasurement) -> Double {
            SoftScore.score(
                measurement.value, ideal: measurement.ideal ?? 0...0, acceptable: measurement.acceptable ?? 0...0,
                knee: measurement.knee)
        }
        let foot = bench.share * score(past) + (1 - bench.share) * score(direct)
        let value = ((sides.map(score) + [foot]).min() ?? 1) * 1e9
        let total = value.rounded() / 1e9
        var measurements = sides
        if bench.share < 1 - 1e-9 { measurements.append(direct) }
        measurements.append(past)
        if bench.share < 1 - 1e-9 {
            measurements.append(
                RuleMeasurement(
                    key: "footBenchShare", name: "share of \(bench.bench.id) at the foot", value: bench.share,
                    unit: .ratio))
        }
        let summary = measurements.map { "\($0.name) \($0.described)" }.joined(separator: "; ")
        return finding(
            total > 0 ? .pass : .fail, "\(bed.name), with \(bench.bench.name) at its foot: \(summary).",
            itemIDs: [bed.id], measurements: measurements, score: total)
    }
}

extension BedSideAccessRule {
    /// The side clearance's knee: `bedSideKnee`, scoring `twoTierKneeScore`.
    static func sideKnee(_ c: RuleConstants) -> SoftScore.Knee {
        SoftScore.Knee(value: c.bedSideKnee, score: c.twoTierKneeScore)
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "sideClearance", unit: .meters, ideal: c.bedSideIdeal, acceptable: c.bedSideAcceptable,
                knee: Self.sideKnee(c),
                constants: ["bedSideIdeal", "bedSideAcceptable", "bedSideKnee", "twoTierKneeScore"]),
            RuleThreshold(
                key: "footClearance", unit: .meters, ideal: c.bedFootIdeal, acceptable: c.bedFootAcceptable,
                constants: ["bedFootIdeal", "bedFootAcceptable"]),
            RuleThreshold(
                key: "footPastBench", unit: .meters, ideal: c.bedFootIdeal, acceptable: c.bedFootAcceptable,
                constants: ["bedFootIdeal", "bedFootAcceptable"]),
            RuleThreshold(key: "footBenchShare", unit: .ratio, constants: FootBench.constantsRead),
        ]
    }

    public var constantsRead: [String] {
        ["bedSideIdeal", "bedSideAcceptable", "bedSideKnee", "twoTierKneeScore", "bedFootIdeal", "bedFootAcceptable"]
            + ContextConstants.accessPoints
            + ContextConstants.sweeps
    }
}
