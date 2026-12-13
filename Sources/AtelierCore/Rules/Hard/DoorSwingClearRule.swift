import Foundation

/// No floor item stands in the sector a hinged, inward-swinging door sweeps. A door without an annotation is treated as
/// swinging inward from either hinge; sliding, pocket, bifold and outward doors sweep nothing. A hinged pair of doors
/// sweeps two sectors, each half the opening's width, one from each end, and is one finding, as one opening (decision
/// 860).
public struct DoorSwingClearRule: DesignRule {
    public let id: RuleID = "doorSwingClear"
    public let name = "Door swing clear"
    public let severity = Severity.hard
    public let rationale = "A door that hits furniture cannot open fully."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let swinging = context.room.openings.compactMap { opening -> (Opening, [ConvexShape])? in
            let sectors = context.prepared.swingSectors[opening.id] ?? []
            return sectors.isEmpty ? nil : (opening, sectors)
        }
        guard !swinging.isEmpty else { return [notApplicable("No door swings into the room.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return swinging.map { opening, sectors in
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, depth: Double)? in
                let shape = item.footprint.shape
                let depths = sectors.compactMap { shape.minimumTranslation(awayFrom: $0)?.length }
                return depths.max().map { (item, $0) }
            }
            let clearance = sectors.map { Overlay(.shape($0), kind: .clearance) }
            guard let deepest = hits.map(\.depth).max() else {
                return finding(
                    .pass, "\(opening.id) swings clear.", openingIDs: [opening.id], overlays: clearance)
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail, "\(names) is in the swing of \(opening.id).", itemIDs: hits.map(\.item.id),
                openingIDs: [opening.id],
                measurements: [
                    RuleMeasurement(
                        key: "swingReach", name: "reach into the swing", value: deepest, unit: .meters,
                        acceptable: 0...0)
                ],
                overlays: clearance + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }
}

extension DoorSwingClearRule {
    public func thresholds(_ _: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(key: "swingReach", unit: .meters, acceptable: 0...0)
        ]
    }

    public var constantsRead: [String] {
        []
    }
}
