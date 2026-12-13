import Foundation

/// Pieces that belong against a wall sit back to it, and a sofa either backs onto something or leaves a walkway
/// behind it.
///
/// A bookshelf or shelving unit, dresser, TV stand, sideboard, console table or bed head is at most 0.08 m from the wall behind it; a
/// console table may instead back onto another piece, such as the back of a sofa, and a crib's gap is the nearest of its
/// head's and its two long sides' to a wall (decision 837). Any gap past 0.15 m scores 0, far
/// from a wall included: a case piece standing free in the room reads as misplaced. A sofa is within 0.15 m of whatever
/// stands behind it (a wall, a console) or has at least 0.91 m there; 0.15–0.60 m behind any of these fails. A sofa's
/// gap is judged against whichever of the two good states is nearer.
public struct WallAnchoringRule: DesignRule {
    public let id: RuleID = "wallAnchoring"
    public let name = "Anchored to the wall"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "Case pieces and beds look deliberate against a wall; a bookshelf, dresser or sideboard standing free in the "
        + "room reads as misplaced, however far from the wall it stands. A narrow gap behind a sofa is wasted space "
        + "that collects clutter; either close it or make it a walkway."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let findings = context.layout.items.filter { $0.mount == .floor }.compactMap { item -> RuleFinding? in
            let box = item.footprint
            if item.kind.isSofa {
                let gap = context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: [item.id])
                let againstWall =
                    gap <= (constants.sofaAgainstWall.upperBound + constants.sofaWalkwayBehindAcceptable.lowerBound) / 2
                let measurement = RuleMeasurement(
                    key: againstWall ? "sofaAgainstWall" : "sofaWalkwayBehind", name: "clear space behind", value: gap,
                    unit: .meters,
                    ideal: againstWall ? constants.sofaAgainstWall : constants.sofaWalkwayBehindIdeal,
                    acceptable: againstWall ? constants.sofaAgainstWall : constants.sofaWalkwayBehindAcceptable)
                return scored(
                    "\(item.name) has \(measurement.described) behind it.", itemIDs: [item.id],
                    measurements: [measurement])
            }
            guard item.kind.wantsWallAnchoring else { return nil }
            var gap = context.wallDistance(from: box.backEdge, direction: -box.forward)
            if item.kind == .crib {
                // A crib stands with its head or either long side to a wall; the nearest of the three counts
                // (decision 837).
                gap = min(
                    gap, context.wallDistance(from: box.leftEdge, direction: -box.right),
                    context.wallDistance(from: box.rightEdge, direction: box.right))
            }
            if item.kind == .consoleTable {
                gap = min(gap, context.clearDistance(from: box.backEdge, direction: -box.forward, ignoring: [item.id]))
            }
            let measurement = RuleMeasurement(
                key: "backGap", name: "gap behind it", value: gap, unit: .meters, ideal: constants.anchoredBackGapIdeal,
                acceptable: constants.anchoredBackGapAcceptable)
            return scored(
                "\(item.name) stands \(measurement.described) from the wall behind it.", itemIDs: [item.id],
                measurements: [measurement])
        }
        return findings.isEmpty ? [notApplicable("No sofa or piece that belongs against a wall.")] : findings
    }
}

extension WallAnchoringRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "sofaAgainstWall", unit: .meters, ideal: c.sofaAgainstWall, acceptable: c.sofaAgainstWall,
                constants: ["sofaAgainstWall", "sofaWalkwayBehindAcceptable"]),
            RuleThreshold(
                key: "sofaWalkwayBehind", unit: .meters, ideal: c.sofaWalkwayBehindIdeal,
                acceptable: c.sofaWalkwayBehindAcceptable,
                constants: ["sofaWalkwayBehindIdeal", "sofaWalkwayBehindAcceptable", "sofaAgainstWall"]),
            RuleThreshold(
                key: "backGap", unit: .meters, ideal: c.anchoredBackGapIdeal, acceptable: c.anchoredBackGapAcceptable,
                constants: ["anchoredBackGapIdeal", "anchoredBackGapAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "anchoredBackGapIdeal", "anchoredBackGapAcceptable", "sofaAgainstWall", "sofaWalkwayBehindIdeal",
            "sofaWalkwayBehindAcceptable",
        ] + ContextConstants.sweeps
    }
}
