import Foundation

/// Every lounge seat (a sofa, loveseat, sectional or armchair, reading chairs included) faces into the room, not a wall
/// or a corner: straight ahead of its front edge the floor runs at least 1.2 m to the first wall or floor-blocking
/// fixed feature, scoring 0 at 0.6 m, and the room's center does not lie behind the seat, scoring 0 at 1.0 m behind.
///
/// The wall reading is the sweep of the seat's front edge along its facing to walls and floor-blocking features only
/// (`RuleContext.wallDistance`); items ahead are `frontIsOpen`'s. The room's center is the centroid of the outline, and
/// the second reading is how far it lies behind the seat's center, measured along the facing (on the line through the
/// center parallel to the front edge), 0 when it lies on or ahead of that line. That is the angle the owner asked
/// about, read as a distance so it does not jump when a seat stands near the center: a seat facing away from the room's
/// center reads more than 0 only once the center is behind it, and a seat standing on the room's center reads 0
/// whichever way it turns (fix round 1 of Task 6b; it was read from the front edge, which charged a seat on the center
/// half its depth).
///
/// A seat facing its zone's focal point (its own `zoneID`, else the zone whose focal point it is) is not marked down
/// for facing the wall that holds it: the finding scores the better of the room readings and how squarely the seat
/// faces the focal point, the angle `seatingFacesFocal` reads (from the middle of the front edge, ideally within 15°,
/// scoring 0 at 30°), so a sofa turned to a TV on a wall, a fireplace or a window scores 1, and the score has no step
/// as the seat turns away from it. A window counts only when it is the zone's focal point: a chair turned to a window
/// that its zone does not name is judged like one turned to any wall, so naming the window is what exempts it. Benches,
/// desk chairs and dining chairs are not judged. The overlay draws, for a
/// seat scoring under 1, the reading ahead and the line to the room's center.
public struct SeatFacesRoomRule: DesignRule {
    public let id: RuleID = "seatFacesRoom"
    public let name = "Seats face the room"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A chair or sofa should look into the room, toward the people and the view, not at a nearby wall or into a "
        + "corner; one turned to what its group is arranged around is exempt."

    public init() {}

    static let kinds: Set<FurnitureKind> = [.sofa, .loveseat, .sectional, .armchair]

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let seats = context.layout.items.filter { $0.mount == .floor && Self.kinds.contains($0.kind) }
        guard !seats.isEmpty else { return [notApplicable("No sofa, loveseat, sectional or armchair.")] }
        let center = context.outline.centroid
        return seats.map { seat in
            let box = seat.footprint
            let front = box.frontEdge.midpoint
            let ahead = context.wallDistance(from: box.frontEdge, direction: box.forward, includingFeatures: true)
            let behind = max(0, -(center - seat.position).dot(box.forward))
            let wall = RuleMeasurement(
                key: "wallAhead", name: "clear to the wall ahead of \(seat.id)", value: ahead, unit: .meters,
                ideal: constants.seatWallAheadIdeal, acceptable: constants.seatWallAheadAcceptable)
            let middle = RuleMeasurement(
                key: "centerBehind", name: "room's center behind \(seat.id)", value: behind, unit: .meters,
                ideal: constants.seatCenterBehindIdeal, acceptable: constants.seatCenterBehindAcceptable)
            var measurements = [wall, middle]
            var room = 1.0
            for measurement in measurements {
                room = min(
                    room,
                    measurement.value.isFinite
                        ? SoftScore.score(
                            measurement.value, ideal: measurement.ideal ?? 0...0,
                            acceptable: measurement.acceptable ?? 0...0) : 0)
            }
            var score = room
            var focalPhrase = ""
            if let zone = context.zone(of: seat), let focal = context.focalPosition(of: zone),
                focal.distance(to: front) > 1e-9
            {
                let angle = acos(min(max((focal - front).normalized.dot(box.forward), -1), 1)) * 180 / .pi
                let facing = RuleMeasurement(
                    key: "focalAngle", name: "angle to the focal point of zone '\(zone.id)'", value: angle,
                    unit: .degrees, ideal: constants.seatingFacingAngleIdeal,
                    acceptable: constants.seatingFacingAngleAcceptable)
                measurements.append(facing)
                let focalScore = SoftScore.score(
                    angle, ideal: constants.seatingFacingAngleIdeal, acceptable: constants.seatingFacingAngleAcceptable)
                if focalScore > room {
                    score = focalScore
                    focalPhrase =
                        "; it faces the focal point of zone '\(zone.id)' \(facing.described) off, which counts instead"
                }
            }
            score = (score * 1e9).rounded() / 1e9
            var overlays: [Overlay] = []
            if context.buildsDetail, score < 1 {
                if ahead.isFinite {
                    overlays.append(
                        Overlay(.segment(Segment(a: front, b: front + box.forward * ahead)), kind: .measurement))
                }
                overlays.append(Overlay(.segment(Segment(a: seat.position, b: center)), kind: .measurement))
            }
            return finding(
                score > 0 ? .pass : .fail,
                "\(seat.name) has \(wall.described) to the wall ahead"
                    + (behind > 0
                        ? ", with the room's center \(middle.described) behind it"
                        : " and faces the room's center") + "\(focalPhrase).",
                itemIDs: [seat.id], measurements: measurements, score: score, overlays: overlays)
        }
    }
}

extension SeatFacesRoomRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "wallAhead", unit: .meters, ideal: c.seatWallAheadIdeal, acceptable: c.seatWallAheadAcceptable,
                constants: ["seatWallAheadIdeal", "seatWallAheadAcceptable"]),
            RuleThreshold(
                key: "centerBehind", unit: .meters, ideal: c.seatCenterBehindIdeal,
                acceptable: c.seatCenterBehindAcceptable,
                constants: ["seatCenterBehindIdeal", "seatCenterBehindAcceptable"]),
            RuleThreshold(
                key: "focalAngle", unit: .degrees, ideal: c.seatingFacingAngleIdeal,
                acceptable: c.seatingFacingAngleAcceptable,
                constants: ["seatingFacingAngleIdeal", "seatingFacingAngleAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "seatWallAheadIdeal", "seatWallAheadAcceptable", "seatCenterBehindIdeal", "seatCenterBehindAcceptable",
            "seatingFacingAngleIdeal", "seatingFacingAngleAcceptable",
        ] + ContextConstants.sweeps
    }
}
