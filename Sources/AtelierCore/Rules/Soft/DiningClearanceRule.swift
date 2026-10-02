import Foundation

/// A dining table has at least 0.91 m of clear floor on every side, from its edge to the nearest wall or item other
/// than its own chairs (dining chairs within 0.5 m of it).
public struct DiningClearanceRule: DesignRule {
    public let id: RuleID = "diningClearance"
    public let name = "Dining clearance"
    public let severity = Severity.soft(weight: 3)
    public let rationale = "Diners need room to pull their chairs out and sit down, and others to walk behind them."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let tables = context.layout.items.filter { $0.kind == .diningTable && $0.mount == .floor }
        guard !tables.isEmpty else { return [notApplicable("No dining table.")] }
        return tables.map { table in
            let box = table.footprint
            let chairs = context.layout.items.filter {
                $0.kind == .diningChair && $0.footprint.shape.distance(to: box.shape) <= constants.diningChairReach
            }
            let ignoring = Set([table.id] + chairs.map(\.id))
            let sides = [
                (box.frontEdge, box.forward), (box.backEdge, -box.forward), (box.leftEdge, -box.right),
                (box.rightEdge, box.right),
            ]
            let clear = sides.map { context.clearDistance(from: $0.0, direction: $0.1, ignoring: ignoring) }.min() ?? 0
            let measurement = RuleMeasurement(
                key: "clearAround", name: "clear around the table", value: clear, unit: .meters,
                ideal: constants.diningClearanceIdeal,
                acceptable: constants.diningClearanceAcceptable)
            return scored(
                "\(table.name) has \(measurement.described) clear on its tightest side.",
                itemIDs: [table.id] + chairs.map(\.id), measurements: [measurement])
        }
    }
}

extension DiningClearanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearAround", unit: .meters, ideal: c.diningClearanceIdeal,
                acceptable: c.diningClearanceAcceptable,
                constants: ["diningClearanceIdeal", "diningClearanceAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["diningClearanceIdeal", "diningClearanceAcceptable", "diningChairReach"] + ContextConstants.sweeps
    }
}
