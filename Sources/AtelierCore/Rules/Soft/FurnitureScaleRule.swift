import Foundation

/// Furniture is sized to the room and to each other: a sofa spans at most 2/3 of the wall behind it, a coffee table is
/// 1/2–2/3 as long as its sofa, a TV stand is at least as wide as its TV, and floor items cover 20–50% of the floor
/// (rugs excluded). One finding per sofa, coffee table and TV, and one for the floor coverage.
public struct FurnitureScaleRule: DesignRule {
    public let id: RuleID = "furnitureScale"
    public let name = "Furniture scale"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "Pieces read as right when they are in proportion: to the wall they sit on, to each other, and to the room, "
        + "which should be neither crowded nor bare."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let items = context.layout.items
        var findings: [RuleFinding] = []
        for sofa in items where sofa.kind.isSofa && sofa.mount == .floor {
            guard let wall = context.wall(behind: sofa) else { continue }
            let share = RuleMeasurement(
                key: "sofaToWall", name: "share of \(wall.id) it spans", value: sofa.size.width / wall.length,
                unit: .ratio,
                ideal: constants.sofaToWallIdeal, acceptable: constants.sofaToWallAcceptable)
            findings.append(
                scored(
                    "\(sofa.name) spans \(share.described) of \(wall.id).", itemIDs: [sofa.id], measurements: [share]))
        }
        for table in items where table.kind == .coffeeTable && table.mount == .floor {
            guard let sofa = context.sofa(facing: table) else { continue }
            let share = RuleMeasurement(
                key: "coffeeTableToSofa", name: "length as a share of the sofa's",
                value: max(table.size.width, table.size.depth) / sofa.size.width,
                unit: .ratio, ideal: constants.coffeeTableToSofaIdeal, acceptable: constants.coffeeTableToSofaAcceptable
            )
            findings.append(
                scored(
                    "\(table.name) is \(share.described) as long as \(sofa.name).", itemIDs: [table.id, sofa.id],
                    measurements: [share]))
        }
        for tv in items where tv.kind == .tv {
            let shape = tv.footprint.shape
            guard
                let stand = items.first(where: {
                    $0.kind == .tvStand
                        && ($0.footprint.shape.overlaps(shape) || $0.footprint.shape.contains(tv.position))
                })
            else { continue }
            let share = RuleMeasurement(
                key: "standToTV", name: "stand width over the TV's", value: stand.size.width / tv.size.width,
                unit: .ratio,
                ideal: constants.tvStandToTVIdeal, acceptable: constants.tvStandToTVAcceptable)
            findings.append(
                scored(
                    "\(stand.name) is \(share.described) times as wide as \(tv.name).", itemIDs: [stand.id, tv.id],
                    measurements: [share]))
        }
        if !context.floorItems.isEmpty {
            let covered = context.floorItems.map { $0.footprint.shape.area }.reduce(0, +)
            let share = RuleMeasurement(
                key: "floorCoverage", name: "share of the floor covered", value: covered / context.outline.area,
                unit: .ratio,
                ideal: constants.floorCoverageIdeal, acceptable: constants.floorCoverageAcceptable)
            findings.append(
                scored(
                    "Furniture covers \(String(format: "%.0f", share.value * 100))% of the floor.",
                    itemIDs: context.floorItems.map(\.id), measurements: [share]))
        }
        return findings.isEmpty ? [notApplicable("No furniture to size.")] : findings
    }
}

extension FurnitureScaleRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "sofaToWall", unit: .ratio, ideal: c.sofaToWallIdeal, acceptable: c.sofaToWallAcceptable,
                constants: ["sofaToWallIdeal", "sofaToWallAcceptable"]),
            RuleThreshold(
                key: "coffeeTableToSofa", unit: .ratio, ideal: c.coffeeTableToSofaIdeal,
                acceptable: c.coffeeTableToSofaAcceptable,
                constants: ["coffeeTableToSofaIdeal", "coffeeTableToSofaAcceptable"]),
            RuleThreshold(
                key: "standToTV", unit: .ratio, ideal: c.tvStandToTVIdeal, acceptable: c.tvStandToTVAcceptable,
                constants: ["tvStandToTVIdeal", "tvStandToTVAcceptable"]),
            RuleThreshold(
                key: "floorCoverage", unit: .ratio, ideal: c.floorCoverageIdeal, acceptable: c.floorCoverageAcceptable,
                constants: ["floorCoverageIdeal", "floorCoverageAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "sofaToWallIdeal", "sofaToWallAcceptable", "coffeeTableToSofaIdeal", "coffeeTableToSofaAcceptable",
            "tvStandToTVIdeal", "tvStandToTVAcceptable", "floorCoverageIdeal", "floorCoverageAcceptable",
        ] + ContextConstants.wallBehind
    }
}
