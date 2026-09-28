import Foundation

/// No floor item taller than a window's sill plus 0.10 m stands within 0.30 m in front of the window. Pass or fail per
/// window.
public struct WindowBlockingRule: DesignRule {
    public let id: RuleID = "windowBlocking"
    public let name = "Windows unblocked"
    public let severity = Severity.soft(weight: 2)
    public let rationale = "Tall furniture against a window blocks light and the view."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let windows = context.room.openings.filter { $0.kind == .window }
        guard !windows.isEmpty else { return [notApplicable("No windows.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return windows.compactMap { window in
            guard let zone = window.approachZone(in: context.room, depth: constants.windowZoneDepth) else { return nil }
            let area = context.clippedToRoom(zone)
            let limit = window.sillHeight + constants.windowSillAllowance
            let blocking = context.floorItems.filter { item in
                item.elevation + item.size.height > limit + 1e-9
                    && area.clipped(to: item.footprint.shape).area > 1e-9
            }
            guard let tallest = blocking.map({ $0.elevation + $0.size.height }).max() else {
                return judged(true, "Nothing tall stands in front of \(window.id).", openingIDs: [window.id])
            }
            let names = blocking.map(\.name).joined(separator: ", ")
            return judged(
                false, "\(names) rises \(feetAndInches(tallest - window.sillHeight)) above the sill of \(window.id).",
                itemIDs: blocking.map(\.id), openingIDs: [window.id],
                measurements: [
                    RuleMeasurement(
                        name: "height over the sill", value: tallest - window.sillHeight, unit: .meters,
                        acceptable: -Double.infinity...constants.windowSillAllowance)
                ],
                overlays: [Overlay(.path(area.vertices), kind: .clearance)]
                    + blocking.map { Overlay(.shape($0.footprint.shape), kind: .violation) })
        }
    }
}
