import Foundation

/// No two items that collide intersect (spec section 5, floor occupancy): their footprints overlap and so do their
/// heights, `elevation ..< elevation + height`. Rugs never collide, so a rug under a sofa is fine, and a TV hung above a
/// console clears it. An item a person stood on a seat or a mattress, and what rests on it, does not collide with that
/// piece, whose box reaches up to its back (`Resting.seats`, decision 1874).
///
/// Footprints that penetrate by at most `containmentTolerance` (1 cm), the same allowance `containment` gives a wall,
/// do not overlap (ruling of 2026-09-28): items that touch in a fixture stay touching when a captured room's walls are
/// a fraction of a degree off the axes, and a nightstand placed 1 mm into a bed is not a broken layout. Penetration is
/// measured as depth, the shortest move that separates the two footprints, not as shared area.
public struct NoOverlapRule: DesignRule {
    public let id: RuleID = "noOverlap"
    public let name = "No overlapping items"
    public let severity = Severity.hard
    public let rationale = "Two pieces of furniture cannot occupy the same space."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let items = context.layout.items.filter { $0.kind.occupiesFloor }
        guard items.count >= 2 else { return [notApplicable("Fewer than two items can collide.")] }
        let tolerance = context.constants.containmentTolerance
        let seats = Resting.seats(under: context.layout.items, tolerance: context.constants.restingTolerance)
        var findings: [RuleFinding] = []
        for (index, first) in items.enumerated() {
            for second in items[(index + 1)...] where heightsOverlap(first, second) {
                if seats[first.id]?.contains(second.id) == true || seats[second.id]?.contains(first.id) == true {
                    continue
                }
                let a = first.footprint.shape
                let b = second.footprint.shape
                guard let push = a.minimumTranslation(awayFrom: b), push.length > tolerance + 1e-9 else { continue }
                let depth = push.length
                findings.append(
                    finding(
                        .fail, "\(first.name) and \(second.name) overlap by \(feetAndInches(depth)).",
                        itemIDs: [first.id, second.id],
                        measurements: [
                            RuleMeasurement(
                                key: "overlap", name: "overlap", value: depth, unit: .meters, acceptable: 0...tolerance)
                        ],
                        overlays: [Overlay(.shape(a), kind: .violation), Overlay(.shape(b), kind: .violation)]))
            }
        }
        let message = "No two items overlap by more than \(feetAndInches(tolerance))."
        return findings.isEmpty ? [finding(.pass, message, itemIDs: items.map(\.id))] : findings
    }

    private func heightsOverlap(_ first: PlacedItem, _ second: PlacedItem) -> Bool {
        first.elevation < second.elevation + second.size.height - 1e-9
            && second.elevation < first.elevation + first.size.height - 1e-9
    }
}

extension NoOverlapRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "overlap", unit: .meters, acceptable: 0...c.containmentTolerance,
                constants: ["containmentTolerance"])
        ]
    }

    public var constantsRead: [String] {
        ["containmentTolerance"]
    }
}
