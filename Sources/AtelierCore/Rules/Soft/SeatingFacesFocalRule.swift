import Foundation

/// The primary seat of each conversation, media and reading zone faces the zone's focal point: within 15° of its
/// facing, and within a quarter of the seat's width (at least 0.30 m) of its center line, scoring 0 at half the width
/// (at least 0.60 m).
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
                key: "angle", name: "angle to the focal point", value: angle, unit: .degrees,
                ideal: constants.seatingFacingAngleIdeal, acceptable: constants.seatingFacingAngleAcceptable)
            let offsetMeasurement = RuleMeasurement(
                key: "offset", name: "sideways offset from the focal point", value: abs(toFocal.dot(box.right)),
                unit: .meters, ideal: Self.offsetIdeal(for: seat, constants),
                acceptable: Self.offsetAcceptable(for: seat, constants))
            return scored(
                "\(seat.name) faces the focal point of zone '\(zone.id)' \(angleMeasurement.described) off, "
                    + "\(offsetMeasurement.described) to the side.",
                itemIDs: [seat.id], measurements: [angleMeasurement, offsetMeasurement],
                overlays: [Overlay(.segment(Segment(a: front, b: focal)), kind: .measurement)])
        }
        return findings.isEmpty ? [notApplicable("No seated zone with a focal point.")] : findings
    }
}

extension SeatingFacesFocalRule {
    /// The ideal sideways offset for `seat`: at most `seatingOffsetIdealShare` of its width, never less than
    /// `seatingOffsetIdeal`.
    static func offsetIdeal(for seat: PlacedItem, _ c: RuleConstants) -> ClosedRange<Double> {
        0...max(c.seatingOffsetIdeal.upperBound, c.seatingOffsetIdealShare * seat.size.width)
    }

    /// The acceptable sideways offset for `seat`: at most `seatingOffsetAcceptableShare` of its width, never less than
    /// `seatingOffsetAcceptable`.
    static func offsetAcceptable(for seat: PlacedItem, _ c: RuleConstants) -> ClosedRange<Double> {
        0...max(c.seatingOffsetAcceptable.upperBound, c.seatingOffsetAcceptableShare * seat.size.width)
    }

    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "angle", unit: .degrees, ideal: c.seatingFacingAngleIdeal,
                acceptable: c.seatingFacingAngleAcceptable,
                constants: ["seatingFacingAngleIdeal", "seatingFacingAngleAcceptable"]),
            // The offset's ranges grow with the seat's width, so they are not declared as one range.
            RuleThreshold(
                key: "offset", unit: .meters,
                constants: [
                    "seatingOffsetIdeal", "seatingOffsetAcceptable", "seatingOffsetIdealShare",
                    "seatingOffsetAcceptableShare",
                ]),
        ]
    }

    public var constantsRead: [String] {
        [
            "seatingFacingAngleIdeal", "seatingFacingAngleAcceptable", "seatingOffsetIdeal", "seatingOffsetAcceptable",
            "seatingOffsetIdealShare", "seatingOffsetAcceptableShare",
        ]
    }
}
