import Foundation

/// No floor item stands on a fixed feature that blocks the floor, such as a column, radiator or built-in.
public struct FixedFeatureClearRule: DesignRule {
    public let id: RuleID = "fixedFeatureClear"
    public let name = "Fixed features clear"
    public let severity = Severity.hard
    public let rationale =
        "Columns, radiators, built-ins and closets are part of the room; furniture cannot stand on them."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let features = context.room.fixedFeatures.filter(\.blocksFloor)
        guard !features.isEmpty else { return [notApplicable("No fixed feature blocks the floor.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return features.map { feature in
            let shape = feature.footprint.shape
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, depth: Double)? in
                item.footprint.shape.minimumTranslation(awayFrom: shape).map { (item, $0.length) }
            }
            guard let deepest = hits.map(\.depth).max() else {
                return finding(.pass, "Nothing stands on \(feature.id).", featureIDs: [feature.id])
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail, "\(names) stands on \(feature.id) (\(words(for: feature.kind))).",
                itemIDs: hits.map(\.item.id), featureIDs: [feature.id],
                measurements: [
                    RuleMeasurement(key: "overlap", name: "overlap", value: deepest, unit: .meters, acceptable: 0...0)
                ],
                overlays: [Overlay(.shape(shape), kind: .clearance)]
                    + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }

    /// The kind for a person to read; the kinds from before cabinetry keep the name their reports have always had.
    private func words(for kind: FixedFeature.Kind) -> String {
        switch kind {
        case .baseCabinet: "base cabinet"
        case .wallCabinet: "wall cabinet"
        case .tallCabinet: "tall cabinet"
        case .shelving: "built-in shelves"
        case .island, .fireplace, .radiator, .builtIn, .column, .closet, .vent, .outlet, .other: kind.rawValue
        }
    }
}

extension FixedFeatureClearRule {
    public func thresholds(_ _: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(key: "overlap", unit: .meters, acceptable: 0...0)
        ]
    }

    public var constantsRead: [String] {
        []
    }
}
