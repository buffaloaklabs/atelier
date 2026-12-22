import Foundation

/// The room has an ambient light (a ceiling fixture), and every reading or work seat has a floor, table or wall lamp
/// within 1.2 m. Reading and work seats are the lounge seats of reading and work zones, and every desk chair. Pass or
/// fail.
///
/// A wall lamp (a sconce, decision 930) serves the task layer, the same as a floor or table lamp: it hangs at the height
/// of a seated or standing person's face and lights what is beside it, a reading chair or a bed, which is what the
/// rule's lamp is for. It is not the ambient layer, which this rule reads from a ceiling fixture alone, so a room with
/// wall lamps and no ceiling light still fails for want of ambient light. Its distance to a seat is measured as any
/// lamp's, footprint to footprint on the plan.
/// Not applicable to a layout with no seats and no floor furniture (lights and wall pieces only): nothing a person uses
/// there needs light.
public struct LightingLayersRule: DesignRule {
    public let id: RuleID = "lightingLayers"
    public let name = "Lighting layers"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A room needs general light to move around in, and task light where people read or work. A wall lamp is task "
        + "light, never the general light."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let items = context.layout.items
        let hasAmbient = Self.hasCeilingLight(context.layout)
        let taskZones = Set(context.layout.zones.filter { $0.purpose == .reading || $0.purpose == .work }.map(\.id))
        let seats = items.filter {
            $0.kind == .deskChair || ($0.kind.isLoungeSeat && $0.zoneID.map(taskZones.contains) == true)
        }
        guard !seats.isEmpty || !context.floorItems.isEmpty else {
            return [notApplicable("No furniture or seats to light.")]
        }
        let lamps = items.filter { $0.kind.isLamp }
        var measurements: [RuleMeasurement] = []
        var unlit: [PlacedItem] = []
        for seat in seats {
            let nearest = lamps.map { $0.footprint.shape.distance(to: seat.footprint.shape) }.min()
            if let nearest {
                measurements.append(
                    RuleMeasurement(
                        key: "lampDistance", name: "distance from \(seat.id) to the nearest lamp", value: nearest,
                        unit: .meters,
                        acceptable: 0...constants.lampReach))
            }
            if (nearest ?? .infinity) > constants.lampReach { unlit.append(seat) }
        }
        var problems: [String] = []
        if !hasAmbient { problems.append("no ceiling light") }
        if !unlit.isEmpty {
            problems.append(
                "no lamp within \(feetAndInches(constants.lampReach)) of \(unlit.map(\.name).joined(separator: ", "))")
        }
        return [
            judged(
                problems.isEmpty,
                problems.isEmpty
                    ? "Ambient light, and a lamp at every reading and work seat."
                    : "The room has \(problems.joined(separator: " and ")).",
                itemIDs: problems.isEmpty ? seats.map(\.id) : unlit.map(\.id), measurements: measurements)
        ]
    }
}

extension LightingLayersRule {
    /// Whether the room has general light, which a ceiling light alone gives.
    static func hasCeilingLight(_ layout: Layout) -> Bool {
        layout.items.contains { $0.kind == .ceilingLight }
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(key: "lampDistance", unit: .meters, acceptable: 0...c.lampReach, constants: ["lampReach"])
        ]
    }

    public var constantsRead: [String] {
        ["lampReach"]
    }
}
