import Foundation

/// From every door and passage, a path at least 0.61 m wide reaches every access point (see `RuleContext`, "Paths").
/// One finding per access point.
public struct PassageConnectivityRule: DesignRule {
    public let id: RuleID = "passageConnectivity"
    public let name = "Everything reachable"
    public let severity = Severity.hard
    public let rationale =
        "A person has to be able to walk from every way into the room to every seat, bed side, desk and storage front."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let width = context.constants.minimumPassageWidth
        guard !context.entries.isEmpty else { return [notApplicable("The room has no door or passage.")] }
        guard !context.accessPoints.isEmpty else { return [notApplicable("No item has an access point.")] }
        return context.accessPoints.map { point in
            let name = context.layout.item(point.itemID)?.name ?? point.itemID
            let unreachable = context.entries.filter { !context.reaches(from: $0, to: point, width: width) }
            guard let first = unreachable.first else {
                return finding(
                    .pass, "\(name) (\(point.side.rawValue)) is reachable.", itemIDs: [point.itemID],
                    openingIDs: context.entries.map(\.id))
            }
            let widest = context.widestPath(from: first, to: point)
            let from = unreachable.map(\.id).joined(separator: ", ")
            let narrowest = context.constants.pathWidthCandidates.min() ?? 0
            let detail =
                widest.map { "the widest way in is \(feetAndInches($0))" }
                ?? "no way in is even \(feetAndInches(narrowest)) wide"
            return finding(
                .fail,
                "\(name) (\(point.side.rawValue)) cannot be reached from \(from) by a path \(feetAndInches(width)) wide; "
                    + "\(detail).",
                itemIDs: [point.itemID], openingIDs: unreachable.map(\.id),
                measurements: [
                    Measurement(
                        name: "widest path from \(first.id)", value: widest ?? 0, unit: .meters,
                        acceptable: width...Double.infinity)
                ],
                overlays: [Overlay(.shape(point.standingZone.shape), kind: .violation)])
        }
    }
}
