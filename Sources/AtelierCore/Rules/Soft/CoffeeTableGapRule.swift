import Foundation

/// A coffee table sits 0.36–0.46 m from the front edge of the sofa that faces it.
public struct CoffeeTableGapRule: DesignRule {
    public let id: RuleID = "coffeeTableGap"
    public let name = "Coffee table reach"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "A coffee table should be close enough to reach a drink from the sofa and far enough for knees and feet."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let findings = context.layout.items.filter { $0.kind == .coffeeTable && $0.mount == .floor }
            .compactMap { table -> RuleFinding? in
                guard let sofa = context.sofa(facing: table) else { return nil }
                let box = sofa.footprint
                let front = box.frontEdge.midpoint
                let gap = table.footprint.corners.map { ($0 - front).dot(box.forward) }.min() ?? 0
                let measurement = RuleMeasurement(
                    key: "gap", name: "gap from the sofa", value: gap, unit: .meters,
                    ideal: constants.coffeeTableGapIdeal,
                    acceptable: constants.coffeeTableGapAcceptable)
                return scored(
                    "\(table.name) is \(measurement.described) from \(sofa.name).", itemIDs: [sofa.id, table.id],
                    measurements: [measurement],
                    overlays: [Overlay(.segment(Segment(a: front, b: front + box.forward * gap)), kind: .measurement)])
            }
        return findings.isEmpty ? [notApplicable("No coffee table in front of a sofa.")] : findings
    }
}

extension CoffeeTableGapRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "gap", unit: .meters, ideal: c.coffeeTableGapIdeal, acceptable: c.coffeeTableGapAcceptable,
                constants: ["coffeeTableGapIdeal", "coffeeTableGapAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["coffeeTableGapIdeal", "coffeeTableGapAcceptable"]
    }
}
