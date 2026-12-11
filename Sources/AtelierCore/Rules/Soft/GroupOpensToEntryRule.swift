import Foundation

/// A seating group opens toward the way people come into it: seen from the group's entry, ideally no part of the
/// group's near side is the back of a seat, and the finding scores 0 when half of it is.
///
/// A group is a conversation, media or reading zone with two or more lounge seats (`RuleContext.loungeSeats(in:)`); a
/// zone with one is not judged. Its entry is the room's main entry (`mainEntryID`) when the room names one, else the
/// door or passage whose point 0.30 m inside the room (`Opening.interiorPoint(in:)`) is nearest the group's center, the
/// mean of its seats' centers (the lower ID on a tie). From that point, the group spans the angle between its outermost
/// seat corners; a seat's back closes the part of that angle its back edge covers, when the entry lies behind the
/// back's line. The measurement is the share of the group's angle the backs cover together, overlaps counted once. An
/// edge seen end on covers nothing, so the share has no step as a seat turns past facing the entry sideways.
///
/// A seat that faces a focal point the room fixes (a fireplace, a window, any fixed feature or opening its zone names)
/// may have its back to the entry: a sofa facing a hearth across the room from the main door has no other way to stand.
/// Its back counts by a ramp on the angle between its facing and the direction to the focal point (the angle
/// `seatingFacesFocal` reads): not at all within `seatingFacingAngleIdeal` (15°), fully beyond
/// `seatingFacingAngleAcceptable` (30°), linearly between, so the rule has no step as the seat turns; its corners stay
/// in the angle the group spans (fix round 1 of Task 6b, the controller's ruling). A TV or any other focal item the
/// layout places is the layout's choice and earns no exemption. `itemIDs` are sorted by ID.
///
/// Readings chosen here: the entry, not the main route through the room, defines the near side; angles, not lengths,
/// so a back nearer the entry closes more of the view; a back is counted wherever it stands, even one hidden behind a
/// seat that faces the entry, which a group arranged as a circle does not have. The overlay draws, for a group scoring
/// under 1, the counted backs and the line from the entry to the group's center.
public struct GroupOpensToEntryRule: DesignRule {
    public let id: RuleID = "groupOpensToEntry"
    public let name = "Groups open to the way in"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A seating group should open toward the way people arrive, so they can walk into it and sit down, not meet a "
        + "row of seat backs and have to walk around them."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let room = context.room
        let purposes: Set<ZonePurpose> = [.conversation, .media, .reading]
        let groups = context.layout.zones.filter { purposes.contains($0.purpose) }.compactMap {
            zone -> (zone: Zone, seats: [PlacedItem])? in
            let seats = context.loungeSeats(in: zone)
            return seats.count >= 2 ? (zone, seats) : nil
        }
        guard !groups.isEmpty else { return [notApplicable("No conversation, media or reading zone with two seats.")] }
        let entries = context.entries.compactMap { entry in entry.interiorPoint(in: room).map { (entry, $0) } }
        guard !entries.isEmpty else { return [notApplicable("The room has no door or passage.")] }
        return groups.map { group in
            let seats = group.seats
            let center = seats.reduce(Vec2(x: 0, z: 0)) { $0 + $1.position } * (1 / Double(seats.count))
            let (entry, point) = Self.entry(for: center, among: entries, mainEntryID: room.mainEntryID)
            let focal: Vec2? =
                switch group.zone.focalPoint {
                case .feature, .opening: context.focalPosition(of: group.zone)
                default: nil
                }
            let reading = Self.closedShare(of: seats, from: point, toward: center) { seat in
                focal.map { Self.counted(seat, facing: $0, constants) } ?? 1
            }
            let measurement = RuleMeasurement(
                key: "closedShare", name: "near side of zone '\(group.zone.id)' closed by seat backs from \(entry.id)",
                value: reading.share, unit: .ratio, ideal: constants.groupClosedShareIdeal,
                acceptable: constants.groupClosedShareAcceptable)
            let names = reading.backs.map(\.seat.name).joined(separator: ", ")
            let exempt = reading.backs.contains { $0.weight < 1 } ? " (partly exempt as facing the focal point)" : ""
            let message =
                reading.backs.isEmpty
                ? "Zone '\(group.zone.id)' is open toward \(entry.id): no seat's back closes it."
                : "Seen from \(entry.id), seat backs close \(measurement.described) of zone '\(group.zone.id)''s near "
                    + "side: \(names)\(exempt)."
            var overlays: [Overlay] = []
            if context.buildsDetail, !reading.backs.isEmpty {
                overlays.append(Overlay(.segment(Segment(a: point, b: center)), kind: .measurement))
                overlays += reading.backs.map { Overlay(.segment($0.seat.footprint.backEdge), kind: .measurement) }
            }
            return scored(
                message, itemIDs: seats.map(\.id).sorted(), openingIDs: [entry.id], measurements: [measurement],
                overlays: overlays)
        }
    }

    /// The group's entry: the room's main entry when it names one, else the entry whose interior point is nearest
    /// `center`, the lower ID on a tie within 1e-9 m.
    static func entry(for center: Vec2, among entries: [(Opening, Vec2)], mainEntryID: String?)
        -> (Opening, Vec2)
    {
        if let id = mainEntryID, let main = entries.first(where: { $0.0.id == id }) { return main }
        return entries.min { first, second in
            let a = first.1.distance(to: center)
            let b = second.1.distance(to: center)
            return a < b - 1e-9 || (abs(a - b) <= 1e-9 && first.0.id < second.0.id)
        }!
    }

    /// How much of `seat`'s back counts when its zone faces a focal point the room fixes at `focal`: none while the seat
    /// faces it within `seatingFacingAngleIdeal`, all of it beyond `seatingFacingAngleAcceptable`, linearly between,
    /// the angle read as `seatingFacesFocal` reads it, from the middle of the front edge (fix round 1 of Task 6b).
    static func counted(_ seat: PlacedItem, facing focal: Vec2, _ c: RuleConstants) -> Double {
        let box = seat.footprint
        let front = box.frontEdge.midpoint
        guard focal.distance(to: front) > 1e-9 else { return 1 }
        let angle = acos(min(max((focal - front).normalized.dot(box.forward), -1), 1)) * 180 / .pi
        let free = c.seatingFacingAngleIdeal.upperBound
        let full = c.seatingFacingAngleAcceptable.upperBound
        guard full - free > 1e-9 else { return angle > free ? 1 : 0 }
        return min(max((angle - free) / (full - free), 0), 1)
    }

    /// The share of the angle `seats` span, seen from `point`, that their backs cover, each back counted by its
    /// `weight` (where backs overlap, the heaviest counts), and the seats whose backs count for some of it, by ID.
    static func closedShare(
        of seats: [PlacedItem], from point: Vec2, toward center: Vec2, weight: (PlacedItem) -> Double = { _ in 1 }
    ) -> (share: Double, backs: [(seat: PlacedItem, low: Double, high: Double, weight: Double)]) {
        let axis = center - point
        guard axis.length > 1e-9 else { return (0, []) }
        let d = axis.normalized
        func angle(_ p: Vec2) -> Double {
            let v = p - point
            return atan2(d.x * v.z - d.z * v.x, d.dot(v))
        }
        let corners = seats.flatMap(\.footprint.corners).map(angle)
        guard let lowest = corners.min(), let highest = corners.max(), highest - lowest > 1e-12 else { return (0, []) }
        var backs: [(seat: PlacedItem, low: Double, high: Double, weight: Double)] = []
        for seat in seats.sorted(by: { $0.id < $1.id }) {
            let box = seat.footprint
            let back = box.backEdge
            // The entry is behind the back's line, so the back faces it.
            guard (point - back.midpoint).dot(box.forward * -1) > 0 else { continue }
            let a = angle(back.a)
            let b = angle(back.b)
            guard abs(a - b) < .pi else { continue }
            let low = max(min(a, b), lowest)
            let high = min(max(a, b), highest)
            let share = min(max(weight(seat), 0), 1)
            if high - low > 1e-12, share > 0 { backs.append((seat, low, high, share)) }
        }
        // Over each stretch between consecutive interval ends, the heaviest back covering it.
        let ends = Set(backs.flatMap { [$0.low, $0.high] }).sorted()
        var covered = 0.0
        for (start, end) in zip(ends, ends.dropFirst()) {
            let middle = (start + end) / 2
            let heaviest = backs.filter { $0.low <= middle && middle <= $0.high }.map(\.weight).max() ?? 0
            covered += (end - start) * heaviest
        }
        let share = min(max(covered / (highest - lowest), 0), 1)
        return ((share * 1e9).rounded() / 1e9, backs)
    }
}

extension GroupOpensToEntryRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "closedShare", unit: .ratio, ideal: c.groupClosedShareIdeal,
                acceptable: c.groupClosedShareAcceptable,
                constants: ["groupClosedShareIdeal", "groupClosedShareAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        [
            "groupClosedShareIdeal", "groupClosedShareAcceptable", "seatingFacingAngleIdeal",
            "seatingFacingAngleAcceptable",
        ] + ContextConstants.entries
    }
}
