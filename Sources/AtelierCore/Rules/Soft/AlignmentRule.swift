import Foundation

/// Every floor item is parallel or perpendicular to its nearest wall, within 3°. Plants and floor lamps are round in
/// practice and are not judged.
public struct AlignmentRule: DesignRule {
    public let id: RuleID = "alignment"
    public let name = "Aligned to the walls"
    public let severity = Severity.soft(weight: 1)
    public let rationale = "Furniture squared to the room looks intentional; a few degrees off looks like a mistake."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let findings = context.layout.items.filter {
            $0.mount == .floor && $0.kind != .plant && $0.kind != .floorLamp
        }.compactMap { item -> RuleFinding? in
            guard let nearest = context.nearestWall(to: item) else { return nil }
            let measurement = RuleMeasurement(
                name: "turn from its nearest wall", value: nearest.angleDegrees, unit: .degrees,
                ideal: constants.alignmentIdeal, acceptable: constants.alignmentAcceptable)
            return scored(
                "\(item.name) is turned \(measurement.described) from \(nearest.wall.id).", itemIDs: [item.id],
                measurements: [measurement])
        }
        return findings.isEmpty ? [notApplicable("No floor items to align.")] : findings
    }
}
