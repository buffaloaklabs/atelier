import Foundation

/// The primary seat of each conversation, media and reading zone faces the zone's focal point: within 15° and
/// 0.30 m of its center line.
///
/// The primary seat is the zone's widest lounge seat. The angle is between the seat's facing and the direction from
/// the middle of its front edge to the focal point; the offset is how far the focal point lies to one side of the
/// line the seat faces along. The finding scores the worse of the two.
public struct SeatingFacesFocalRule: DesignRule {
    public let id: RuleID = "seatingFacesFocal"
    public let name = "Seating faces the focal point"
    public let severity = Severity.soft(weight: 3)
    public let rationale =
        "The main seat should look straight at what the area is arranged around, not crane toward it."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let purposes: Set<ZonePurpose> = [.conversation, .media, .reading]
        let findings = context.layout.zones.filter { purposes.contains($0.purpose) }.compactMap {
            zone -> RuleFinding? in
            guard let focal = context.focalPosition(of: zone), let seat = context.primarySeat(in: zone) else {
                return nil
            }
            let box = seat.footprint
            let front = box.frontEdge.midpoint
            let toFocal = focal - front
            let angle = acos(min(max(toFocal.normalized.dot(box.forward), -1), 1)) * 180 / .pi
            let angleMeasurement = RuleMeasurement(
                name: "angle to the focal point", value: angle, unit: .degrees,
                ideal: constants.seatingFacingAngleIdeal, acceptable: constants.seatingFacingAngleAcceptable)
            let offsetMeasurement = RuleMeasurement(
                name: "sideways offset from the focal point", value: abs(toFocal.dot(box.right)), unit: .meters,
                ideal: constants.seatingOffsetIdeal, acceptable: constants.seatingOffsetAcceptable)
            return scored(
                "\(seat.name) faces the focal point of zone '\(zone.id)' \(angleMeasurement.described) off, "
                    + "\(offsetMeasurement.described) to the side.",
                itemIDs: [seat.id], measurements: [angleMeasurement, offsetMeasurement],
                overlays: [Overlay(.segment(Segment(a: front, b: focal)), kind: .measurement)])
        }
        return findings.isEmpty ? [notApplicable("No seated zone with a focal point.")] : findings
    }
}
