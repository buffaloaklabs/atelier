import Foundation

/// The widest path between each pair of entries, and from the main entry to each zone, is at least 0.91 m. A zone's
/// width is stage one of reaching an item (spec section 6): the widest walkway into the grown use zone of the zone's
/// best access point (`RuleContext.bestAccess(to:from:)`). The overlay draws the route a 0.61 m walkway takes.
///
/// A zone is reached at its main item, the largest item in it that occupies the floor (the sofa of a media zone, the
/// bed of a sleeping zone, the table of a dining zone), through whichever of its access points has the widest way in.
/// A main item without access points, such as a dining table, is reached through the zone's other access points (its
/// chairs).
public struct PrimaryWalkwayRule: DesignRule {
    public let id: RuleID = "primaryWalkway"
    public let name = "Primary walkways"
    public let severity = Severity.soft(weight: 3)
    public let rationale =
        "The main routes through a room, between its doors and from the main door to each area, should let a person "
        + "walk straight through without turning sideways."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        var findings: [RuleFinding] = []
        for (index, first) in context.entries.enumerated() {
            for second in context.entries[(index + 1)...] {
                let widest = context.widestPath(from: first, to: second)
                let measurement = RuleMeasurement(
                    name: "widest path between \(first.id) and \(second.id)", value: widest ?? 0, unit: .meters,
                    ideal: constants.primaryWalkwayIdeal, acceptable: constants.primaryWalkwayAcceptable)
                let route = widest.flatMap {
                    context.walkway(from: first, to: second, width: min($0, constants.minimumPassageWidth))
                }
                findings.append(
                    scored(
                        "The widest path between \(first.id) and \(second.id) is \(measurement.described).",
                        openingIDs: [first.id, second.id], measurements: [measurement],
                        overlays: route.map { [Overlay(.path($0), kind: .walkway)] } ?? []))
            }
        }
        if let main = context.mainEntry {
            for zone in context.layout.zones {
                guard let target = context.mainItem(of: zone), let best = context.bestAccess(to: zone, from: main)
                else { continue }
                let measurement = RuleMeasurement(
                    name: "widest path from \(main.id)", value: best.width, unit: .meters,
                    ideal: constants.primaryWalkwayIdeal, acceptable: constants.primaryWalkwayAcceptable)
                let route =
                    best.width > 0
                    ? context.walkway(
                        from: main, to: best.point, width: min(best.width, constants.minimumPassageWidth)) : nil
                findings.append(
                    scored(
                        "The widest path from \(main.id) to \(target.name) in zone '\(zone.id)' is "
                            + "\(measurement.described).",
                        itemIDs: [target.id], openingIDs: [main.id], measurements: [measurement],
                        overlays: route.map { [Overlay(.path($0), kind: .walkway)] } ?? []))
            }
        }
        return findings.isEmpty
            ? [notApplicable("Only one entry, and no zone holds an item a person walks up to.")] : findings
    }
}
