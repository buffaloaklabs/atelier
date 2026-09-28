import Foundation

/// From every door and passage, a walkway at least 0.61 m wide reaches every item's use zone, and from there the
/// access point is reachable through a gap of at least 0.35 m inside that zone (spec section 6, "Reaching an item";
/// see `RuleContext`). One finding per access point.
///
/// A room with no door or passage fails with one finding that says so, since nothing can be reached; a layout with
/// nothing to reach is not judged.
///
/// A failing finding measures the first entry that does not reach the item: the widest walkway into the grown use
/// zone when the walkway does not arrive, or else the widest last step inside the zone.
public struct PassageConnectivityRule: DesignRule {
    public let id: RuleID = "passageConnectivity"
    public let name = "Everything reachable"
    public let severity = Severity.hard
    public let rationale =
        "A person has to be able to walk from every way into the room to every seat, bed side, desk and storage front, "
        + "and then step in to use it."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let walkway = constants.minimumPassageWidth
        guard !context.accessPoints.isEmpty else { return [notApplicable("No item has an access point.")] }
        guard !context.entries.isEmpty else {
            // Reachability cannot be checked, and a capture that missed the door should be noticed.
            var itemIDs: [String] = []
            for point in context.accessPoints where !itemIDs.contains(point.itemID) { itemIDs.append(point.itemID) }
            return [finding(.fail, "Nothing can be reached: the room has no door or passage.", itemIDs: itemIDs)]
        }
        return context.accessPoints.map { point in
            let name = context.layout.item(point.itemID)?.name ?? point.itemID
            let reaches = context.entries.map { (entry: $0, reach: context.reach(from: $0, to: point)) }
            let unreachable = reaches.filter { !$0.reach.isReached }
            guard let first = unreachable.first else {
                return finding(
                    .pass, "\(name) (\(point.side.rawValue)) is reachable.", itemIDs: [point.itemID],
                    openingIDs: context.entries.map(\.id))
            }
            let from = unreachable.map(\.entry.id).joined(separator: ", ")
            let measurement: RuleMeasurement
            let detail: String
            if let step = first.reach.stepWidth {
                measurement = RuleMeasurement(
                    name: "widest step to the access point", value: step, unit: .meters,
                    acceptable: constants.sidleWidth...Double.infinity)
                detail =
                    "a walkway arrives, but the last step to it is \(feetAndInches(step)) wide, under "
                    + "\(feetAndInches(constants.sidleWidth))"
            } else {
                measurement = RuleMeasurement(
                    name: "widest path from \(first.entry.id)", value: first.reach.walkwayWidth, unit: .meters,
                    acceptable: walkway...Double.infinity)
                detail =
                    "the widest walkway to it from \(first.entry.id) is \(feetAndInches(first.reach.walkwayWidth)), "
                    + "under \(feetAndInches(walkway))"
            }
            return finding(
                .fail, "\(name) (\(point.side.rawValue)) cannot be reached from \(from): \(detail).",
                itemIDs: [point.itemID], openingIDs: unreachable.map(\.entry.id), measurements: [measurement],
                overlays: [Overlay(.shape(point.useZone.shape), kind: .violation)])
        }
    }
}
