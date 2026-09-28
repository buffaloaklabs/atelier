import Foundation

/// No floor item stands within 0.91 m in front of a fireplace's opening (its footprint's front). Rugs are exempt; a
/// hearth rug belongs there.
public struct FireplaceClearRule: DesignRule {
    public let id: RuleID = "fireplaceClear"
    public let name = "Fireplace clear"
    public let severity = Severity.hard
    public let rationale = "Sparks and heat need open floor in front of a fireplace."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let clearance = context.constants.fireplaceClearance
        let fireplaces = context.room.fixedFeatures.filter { $0.kind == .fireplace }
        guard !fireplaces.isEmpty else { return [notApplicable("No fireplace.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return fireplaces.map { fireplace in
            let box = fireplace.footprint
            let zone = context.clippedToRoom(box.zone(inFront: clearance).shape)
            let face = box.frontEdge
            let area = Overlay(.path(zone.vertices), kind: .clearance)
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, clear: Double)? in
                let shared = zone.clipped(to: item.footprint.shape)
                guard shared.area > 1e-9 else { return nil }
                return (item, shared.vertices.map { ($0 - face.a).dot(box.forward) }.min() ?? 0)
            }
            guard let nearest = hits.map(\.clear).min() else {
                return finding(
                    .pass, "The floor before \(fireplace.id) is clear.", featureIDs: [fireplace.id], overlays: [area])
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail,
                "\(names) is \(feetAndInches(nearest)) from \(fireplace.id); keep \(feetAndInches(clearance)) clear.",
                itemIDs: hits.map(\.item.id), featureIDs: [fireplace.id],
                measurements: [
                    Measurement(
                        name: "distance from the fireplace", value: nearest, unit: .meters,
                        acceptable: clearance...Double.infinity)
                ],
                overlays: [area] + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }
}
