import Foundation

/// From every door and passage, a walkway at least 0.61 m wide reaches every item's use zone, and from there the
/// access point is reachable through a gap of at least 0.35 m inside that zone (spec section 6, "Reaching an item";
/// see `RuleContext`). One finding per access point.
///
/// A room with no door or passage fails with one finding that says so, whatever the layout holds, since nothing can be
/// reached and a capture that missed the door should be noticed (ruling of 2026-09-28). In a room with an entry, a
/// layout with nothing to reach is not judged.
///
/// A failing finding measures the first entry that does not reach the item: the widest walkway into the grown use
/// zone when the walkway does not arrive, or else the widest last step inside the zone. Its overlays are the use zone,
/// the widest route found from that entry toward the access point with its width marked at the narrowest point, or,
/// when no route leaves the entry at all, a mark at the access point that says so.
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
        guard !context.entries.isEmpty else {
            // Reachability cannot be checked, and a capture that missed the door should be noticed. The finding names
            // the items that have an access point, if any.
            var itemIDs: [String] = []
            for point in context.accessPoints where !itemIDs.contains(point.itemID) { itemIDs.append(point.itemID) }
            return [finding(.fail, "Nothing can be reached: the room has no door or passage.", itemIDs: itemIDs)]
        }
        guard !context.accessPoints.isEmpty else { return [notApplicable("No item has an access point.")] }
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
                    key: "stepWidth", name: "widest step to the access point", value: step, unit: .meters,
                    acceptable: constants.sidleWidth...Double.infinity)
                detail =
                    "a walkway arrives, but the last step to it is "
                    + Self.shortfall(
                        step, under: constants.sidleWidth, accuracy: constants.gridCellSize / 2, wide: true)
            } else {
                measurement = RuleMeasurement(
                    key: "walkwayWidth", name: "widest path from \(first.entry.id)", value: first.reach.walkwayWidth,
                    unit: .meters,
                    acceptable: walkway...Double.infinity)
                detail =
                    "the widest walkway to it from \(first.entry.id) is "
                    + Self.shortfall(first.reach.walkwayWidth, under: walkway, accuracy: constants.gridCellSize / 2)
            }
            var overlays = [Overlay(.shape(point.useZone.shape), kind: .violation)]
            if !context.buildsDetail {
                // No overlays are kept, so the route is not drawn.
            } else if let route = context.widestRoute(from: first.entry, to: point) {
                overlays += route.overlays
            } else {
                overlays.append(Overlay(.shape(marker(at: point.position)), kind: .measurement, label: "no way in"))
            }
            return finding(
                .fail, "\(name) (\(point.side.rawValue)) cannot be reached from \(from): \(detail).",
                itemIDs: [point.itemID], openingIDs: unreachable.map(\.entry.id), measurements: [measurement],
                overlays: overlays)
        }
    }
}

extension RuleContext.WidestRoute {
    /// The route as a walkway, and a mark across it at its narrowest point, as long as the measured width and labeled
    /// with it in feet and inches.
    var overlays: [Overlay] {
        let across = Vec2(x: -direction.z, z: direction.x) * (max(width, 0.1) / 2)
        return [
            Overlay(.path(points), kind: .walkway),
            Overlay(
                .segment(Segment(a: narrowest - across, b: narrowest + across)), kind: .measurement,
                label: feetAndInches(width)),
        ]
    }
}

/// A small diamond around `point`, marking a spot on the plan.
func marker(at point: Vec2) -> ConvexShape {
    let size = 0.12
    return ConvexShape(vertices: [
        point + Vec2(x: 0, z: -size), point + Vec2(x: size, z: 0), point + Vec2(x: 0, z: size),
        point + Vec2(x: -size, z: 0),
    ])
}

extension PassageConnectivityRule {
    /// "`measured`, under `required`" for a message, with " wide" after `measured` when `wide`: in feet and inches, or,
    /// when the two read the same in feet and inches, in meters with as many decimals as tell them apart. A shortfall
    /// of at most `accuracy`, the measurement's own error, says so, since the true width may meet the requirement.
    static func shortfall(_ measured: Double, under required: Double, accuracy: Double, wide: Bool = false) -> String {
        var (a, b) = (feetAndInches(measured), feetAndInches(required))
        if a == b {
            let digits =
                (2...4).first { String(format: "%.\($0)f", measured) != String(format: "%.\($0)f", required) } ?? 4
            (a, b) = (String(format: "%.\(digits)f m", measured), String(format: "%.\(digits)f m", required))
        }
        let within =
            required - measured <= accuracy + 1e-9
            ? ", within the measurement's ±\(String(format: "%g", accuracy * 100)) cm" : ""
        return "\(a)\(wide ? " wide" : ""), under \(b)\(within)"
    }
}

extension PassageConnectivityRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "walkwayWidth", unit: .meters, acceptable: c.minimumPassageWidth...Double.infinity,
                constants: ["minimumPassageWidth"]),
            RuleThreshold(
                key: "stepWidth", unit: .meters, acceptable: c.sidleWidth...Double.infinity, constants: ["sidleWidth"]),
        ]
    }

    public var constantsRead: [String] {
        ContextConstants.routes
    }
}
