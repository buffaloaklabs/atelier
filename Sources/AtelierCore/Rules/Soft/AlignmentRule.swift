import Foundation

/// Every floor item is parallel or perpendicular, within 3°, to a wall it lines up with: its nearest wall, any wall
/// within 1.0 m of its footprint, or the room's dominant wall direction (`RuleContext.dominantWallDirection`); or it
/// faces one of the room's allowed directions (`RoomDirections`, the 45° steps from the room's main direction among
/// them), wherever it stands. The finding measures the smallest of those turns. A chair squared to the room beside a
/// short bay wall at 45° is aligned, so is one turned to match that bay wall, and so is one turned 45° in the middle of
/// a rectangular room. Plants and floor lamps are round in practice and are not judged.
public struct AlignmentRule: DesignRule {
    public let id: RuleID = "alignment"
    public let name = "Aligned to the walls"
    public let severity = Severity.soft(weight: 1)
    public let rationale = "Furniture squared to the room looks intentional; a few degrees off looks like a mistake."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let dominant = context.dominantWallDirection
        let findings = context.layout.items.filter {
            $0.mount == .floor && $0.kind != .plant && $0.kind != .floorLamp
        }.compactMap { item -> RuleFinding? in
            guard let nearest = context.nearestWall(to: item) else { return nil }
            let shape = item.footprint.shape
            let axis = item.footprint.right
            var references = [(name: nearest.wall.id, angle: nearest.angleDegrees)]
            for wall in context.room.walls
            where distance(from: shape, to: wall.segment) <= constants.alignmentWallReach + 1e-9 {
                references.append((wall.id, misalignment(of: axis, with: wall.segment.direction)))
            }
            if let dominant {
                references.append(("the room's walls", misalignment(of: axis, with: dominant)))
            }
            references.append(
                ("the room's directions", context.prepared.directions.nearest(to: item.yawDegrees).difference))
            // The first of the smallest turns: the nearest wall wins a tie.
            guard let best = references.min(by: { $0.angle < $1.angle - 1e-9 }) else { return nil }
            let measurement = RuleMeasurement(
                key: "turn", name: "turn from the walls", value: best.angle, unit: .degrees,
                ideal: constants.alignmentIdeal,
                acceptable: constants.alignmentAcceptable)
            return scored(
                "\(item.name) is turned \(measurement.described) from \(best.name).", itemIDs: [item.id],
                measurements: [measurement])
        }
        return findings.isEmpty ? [notApplicable("No floor items to align.")] : findings
    }
}

extension AlignmentRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "turn", unit: .degrees, ideal: c.alignmentIdeal, acceptable: c.alignmentAcceptable,
                constants: ["alignmentIdeal", "alignmentAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["alignmentIdeal", "alignmentAcceptable", "alignmentWallReach"]
    }
}
