import Foundation

/// Each nightstand stands beside the head end of its bed, at most 0.05 m from it.
///
/// A nightstand belongs to its nearest bed. It is beside the head end when its center lies beyond one of the bed's
/// long sides and between the head edge and one third of the bed's length from it; a center further from the head
/// scores less, down to 0 at `nightstandHeadTolerance` (0.15 m) past that third, and beyond it the nightstand is not
/// paired. One finding per bed, scoring its worst nightstand, since a pair of nightstands reads
/// as a pair only when both are in place.
public struct NightstandPairingRule: DesignRule {
    public let id: RuleID = "nightstandPairing"
    public let name = "Nightstands at the bed"
    public let severity = Severity.soft(weight: 1)
    public let rationale = "A nightstand is used from bed: a lamp, a book and a glass of water within arm's reach."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let beds = context.layout.items.filter { $0.kind == .bed && $0.mount == .floor }
        let nightstands = context.layout.items.filter { $0.kind == .nightstand && $0.mount == .floor }
        guard !beds.isEmpty, !nightstands.isEmpty else { return [notApplicable("No bed with a nightstand.")] }
        return beds.compactMap { bed in
            let box = bed.footprint
            let own = nightstands.filter { nightstand in
                let gap = nightstand.footprint.shape.distance(to: box.shape)
                return beds.allSatisfy { gap <= nightstand.footprint.shape.distance(to: $0.footprint.shape) }
            }
            guard !own.isEmpty else { return nil }
            let headLimit = box.depth * constants.nightstandHeadShare
            let measurements = own.flatMap { nightstand -> [RuleMeasurement] in
                let offset = nightstand.position - box.backEdge.midpoint
                return [
                    RuleMeasurement(
                        key: "gap", name: "gap between \(nightstand.id) and the bed",
                        value: nightstand.footprint.shape.distance(to: box.shape), unit: .meters,
                        ideal: constants.nightstandGapIdeal, acceptable: constants.nightstandGapAcceptable),
                    RuleMeasurement(
                        key: "headDistance", name: "distance of \(nightstand.id) from the head",
                        value: offset.dot(box.forward),
                        unit: .meters, ideal: 0...headLimit,
                        acceptable: 0...(headLimit + constants.nightstandHeadTolerance)),
                    RuleMeasurement(
                        key: "sideReach", name: "reach of \(nightstand.id) past the bed's side",
                        value: abs(offset.dot(box.right)) - box.width / 2, unit: .meters,
                        ideal: 0...Double.infinity, acceptable: 0...Double.infinity),
                ]
            }
            let summary = measurements.map { "\($0.name) \($0.described)" }.joined(separator: "; ")
            return scored("\(bed.name): \(summary).", itemIDs: [bed.id] + own.map(\.id), measurements: measurements)
        }
    }
}

extension NightstandPairingRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "gap", unit: .meters, ideal: c.nightstandGapIdeal, acceptable: c.nightstandGapAcceptable,
                constants: ["nightstandGapIdeal", "nightstandGapAcceptable"]),
            RuleThreshold(
                key: "headDistance", unit: .meters, constants: ["nightstandHeadShare", "nightstandHeadTolerance"]),
            RuleThreshold(key: "sideReach", unit: .meters, ideal: 0...Double.infinity, acceptable: 0...Double.infinity),
        ]
    }

    public var constantsRead: [String] {
        ["nightstandGapIdeal", "nightstandGapAcceptable", "nightstandHeadShare", "nightstandHeadTolerance"]
    }
}
