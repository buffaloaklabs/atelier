import Foundation

/// A desk neither faces a window squarely nor backs onto one: every window lies more than 30° off the desk's
/// front-to-back axis, as seen from the desk's center. A window to the side passes. Pass or fail per desk.
public struct DeskGlareRule: DesignRule {
    public let id: RuleID = "deskGlare"
    public let name = "Desk glare"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "Facing a bright window strains the eyes against a screen; a window behind puts glare on it. Side light is best."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let desks = context.layout.items.filter { $0.kind == .desk && $0.mount == .floor }
        let windows = context.room.openings.filter { $0.kind == .window }
        guard !desks.isEmpty, !windows.isEmpty else { return [notApplicable("No desk with a window in the room.")] }
        return desks.compactMap { desk in
            guard let worst = Self.windowAngles(from: desk, in: context.room).min(by: { $0.angle < $1.angle }) else {
                return nil
            }
            let measurement = RuleMeasurement(
                key: "windowAngle", name: "angle to \(worst.window.id) off the desk's axis", value: worst.angle,
                unit: .degrees,
                acceptable: constants.deskGlareAngle...90)
            let passed = worst.angle > constants.deskGlareAngle
            return judged(
                passed,
                passed
                    ? "\(desk.name) has its windows to the side."
                    : "\(desk.name) lines up with \(worst.window.id), \(String(format: "%.0f", worst.angle))° off its "
                        + "axis.",
                itemIDs: [desk.id], openingIDs: [worst.window.id], measurements: [measurement])
        }
    }
}

extension DeskGlareRule {
    /// Each window of `room`, in its order: how far it lies off `desk`'s front-to-back axis, in degrees from the desk's
    /// center, and whether it is on the side the desk faces.
    static func windowAngles(
        from desk: PlacedItem, in room: Room
    ) -> [(window: Opening, angle: Double, isAhead: Bool)] {
        let forward = desk.footprint.forward
        return room.openings.filter { $0.kind == .window }.compactMap { window in
            guard let center = window.segment(in: room)?.midpoint else { return nil }
            let along = (center - desk.position).normalized.dot(forward)
            return (window, acos(min(abs(along), 1)) * 180 / .pi, along > 0)
        }
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "windowAngle", unit: .degrees, acceptable: c.deskGlareAngle...90, constants: ["deskGlareAngle"])
        ]
    }

    public var constantsRead: [String] {
        ["deskGlareAngle"]
    }
}
