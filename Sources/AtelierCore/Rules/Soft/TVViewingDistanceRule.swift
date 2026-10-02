import Foundation

/// The primary seat's front edge is 1.2–1.6 screen diagonals from the TV's screen. The diagonal is the TV's width
/// divided by 0.8716 (a 16:9 screen); the primary seat is the widest lounge seat in the TV's zone.
public struct TVViewingDistanceRule: DesignRule {
    public let id: RuleID = "tvViewingDistance"
    public let name = "TV viewing distance"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "Too close and the eyes scan the screen; too far and the picture loses detail. Distance scales with screen size."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let findings = context.layout.items.filter { $0.kind == .tv }.compactMap { tv -> RuleFinding? in
            guard let zone = context.zone(of: tv), let seat = context.primarySeat(in: zone) else { return nil }
            let screen = tv.footprint.frontEdge.midpoint
            let front = seat.footprint.frontEdge.midpoint
            let distance = front.distance(to: screen)
            let diagonal = tv.size.width / constants.tvWidthPerDiagonal
            let ratio = RuleMeasurement(
                key: "diagonals", name: "distance in screen diagonals", value: distance / diagonal, unit: .ratio,
                ideal: constants.tvViewingIdeal, acceptable: constants.tvViewingAcceptable)
            let inches = Int((diagonal / Length.metersPerInch).rounded())
            return scored(
                "\(seat.name) is \(feetAndInches(distance)) from the \(inches)-inch screen: \(ratio.described) "
                    + "diagonals.",
                itemIDs: [seat.id, tv.id],
                measurements: [
                    ratio,
                    RuleMeasurement(key: "distance", name: "distance to the screen", value: distance, unit: .meters),
                ],
                overlays: [Overlay(.segment(Segment(a: front, b: screen)), kind: .measurement)])
        }
        return findings.isEmpty ? [notApplicable("No TV with a seat in its zone.")] : findings
    }
}

extension TVViewingDistanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "diagonals", unit: .ratio, ideal: c.tvViewingIdeal, acceptable: c.tvViewingAcceptable,
                constants: ["tvViewingIdeal", "tvViewingAcceptable", "tvWidthPerDiagonal"]),
            RuleThreshold(key: "distance", unit: .meters),
        ]
    }

    public var constantsRead: [String] {
        ["tvWidthPerDiagonal", "tvViewingIdeal", "tvViewingAcceptable"]
    }
}
