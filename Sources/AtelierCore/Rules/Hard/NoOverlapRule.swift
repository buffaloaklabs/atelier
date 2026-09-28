import Foundation

/// No two items that collide intersect (spec section 5, floor occupancy): their footprints overlap and so do their
/// heights, `elevation ..< elevation + height`. Rugs never collide, so a rug under a sofa is fine, and a TV hung above a
/// console clears it.
public struct NoOverlapRule: DesignRule {
    public let id: RuleID = "noOverlap"
    public let name = "No overlapping items"
    public let severity = Severity.hard
    public let rationale = "Two pieces of furniture cannot occupy the same space."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let items = context.layout.items.filter { $0.kind.occupiesFloor }
        guard items.count >= 2 else { return [notApplicable("Fewer than two items can collide.")] }
        var findings: [RuleFinding] = []
        for (index, first) in items.enumerated() {
            for second in items[(index + 1)...] where heightsOverlap(first, second) {
                let a = first.footprint.shape
                let b = second.footprint.shape
                guard let push = a.minimumTranslation(awayFrom: b) else { continue }
                let depth = push.length
                findings.append(
                    finding(
                        .fail, "\(first.name) and \(second.name) overlap by \(feetAndInches(depth)).",
                        itemIDs: [first.id, second.id],
                        measurements: [
                            RuleMeasurement(name: "overlap", value: depth, unit: .meters, acceptable: 0...0)
                        ],
                        overlays: [Overlay(.shape(a), kind: .violation), Overlay(.shape(b), kind: .violation)]))
            }
        }
        return findings.isEmpty ? [finding(.pass, "No items overlap.", itemIDs: items.map(\.id))] : findings
    }

    private func heightsOverlap(_ first: PlacedItem, _ second: PlacedItem) -> Bool {
        first.elevation < second.elevation + second.size.height - 1e-9
            && second.elevation < first.elevation + first.size.height - 1e-9
    }
}
