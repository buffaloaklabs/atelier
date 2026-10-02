import Foundation

/// The floor items' footprint-area-weighted center lies near the room's center: at most 0.10 of the room's
/// bounding-box diagonal away. Rugs are not counted.
public struct BalanceRule: DesignRule {
    public let id: RuleID = "balance"
    public let name = "Visual balance"
    public let severity = Severity.soft(weight: 1)
    public let rationale = "A room with all its weight on one side feels lopsided."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let items = context.floorItems
        guard !items.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        let areas = items.map { $0.footprint.shape.area }
        let total = areas.reduce(0, +)
        let weighted = zip(items, areas).map { $0.position * $1 }.reduce(Vec2.zero, +)
        let center = total > 0 ? weighted * (1 / total) : weighted
        let roomCenter = context.outline.centroid
        let bounds = context.outline.boundingBox
        let diagonal = (bounds.width * bounds.width + bounds.depth * bounds.depth).squareRoot()
        let measurement = RuleMeasurement(
            key: "centerOffset", name: "offset of the furniture's center",
            value: center.distance(to: roomCenter) / diagonal, unit: .ratio,
            ideal: context.constants.balanceIdeal, acceptable: context.constants.balanceAcceptable)
        return [
            scored(
                "The furniture's center is \(feetAndInches(center.distance(to: roomCenter))) from the room's center, "
                    + "\(measurement.described) of its diagonal.",
                measurements: [measurement],
                overlays: [Overlay(.segment(Segment(a: roomCenter, b: center)), kind: .measurement)])
        ]
    }
}

extension BalanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "centerOffset", unit: .ratio, ideal: c.balanceIdeal, acceptable: c.balanceAcceptable,
                constants: ["balanceIdeal", "balanceAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["balanceIdeal", "balanceAcceptable"]
    }
}
