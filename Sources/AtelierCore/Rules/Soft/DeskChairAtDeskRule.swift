import Foundation

/// Every desk chair on the floor is pulled up to one desk and faces it: its center within 0.15 m of the desk's seat
/// line (`seatLine(of:for:)`), and its facing within 15° of the desk's facing reversed.
///
/// Each floor desk chair is judged against one floor desk: the only desk in its zone when there is exactly one, else
/// the desk whose seat line is nearest the chair's center, the lower desk ID on a tie. For a chair facing its desk the
/// distance is the gap between the chair's front and the desk's edge; a chair tucked under its desk would overlap it,
/// which `noOverlap` forbids, so the ideal is reached with the chair's front at the desk's edge or up to 0.15 m from it.
/// The finding scores the lower of the distance and the angle, and its overlay draws the seat line and the distance to
/// it. One finding per desk chair; a desk chair with no desk in the room is not applicable.
public struct DeskChairAtDeskRule: DesignRule {
    public let id: RuleID = "deskChairAtDesk"
    public let name = "Desk chair at its desk"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "A desk chair is for working at the desk: pulled up to its front and facing it. Left across the room or turned "
        + "to a wall, it leaves the desk without a seat."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let floor = context.layout.items.filter { $0.mount == .floor }
        let chairs = floor.filter { $0.kind == .deskChair }
        guard !chairs.isEmpty else { return [notApplicable("No desk chair.")] }
        let desks = floor.filter { $0.kind == .desk }
        return chairs.map { chair in
            guard let desk = Self.desk(for: chair, among: desks) else {
                return notApplicable("No desk for \(chair.name).")
            }
            let line = Self.seatLine(of: desk, for: chair)
            let distance = line.distance(to: chair.position)
            let facing = chair.footprint.forward.dot(-desk.footprint.forward)
            let angle = acos(min(max(facing, -1), 1)) * 180 / .pi
            let distanceMeasurement = RuleMeasurement(
                key: "chairDistance", name: "distance from \(desk.id)'s seat", value: distance, unit: .meters,
                ideal: constants.deskChairDistanceIdeal, acceptable: constants.deskChairDistanceAcceptable)
            let angleMeasurement = RuleMeasurement(
                key: "chairAngle", name: "turn from facing \(desk.id)", value: angle, unit: .degrees,
                ideal: constants.deskChairAngleIdeal, acceptable: constants.deskChairAngleAcceptable)
            return scored(
                "\(chair.name) is \(feetAndInches(distance)) from \(desk.name)'s seat and turned "
                    + String(format: "%.0f°", angle) + " from it.",
                itemIDs: [chair.id, desk.id], measurements: [distanceMeasurement, angleMeasurement],
                overlays: context.buildsDetail
                    ? [
                        Overlay(.segment(line), kind: .measurement),
                        Overlay(
                            .segment(Segment(a: chair.position, b: line.closestPoint(to: chair.position))),
                            kind: .measurement),
                    ] : [])
        }
    }

    /// The desk `chair` is judged against: the only one of `desks` in the chair's zone when there is exactly one, else
    /// the one whose seat line is nearest the chair's center, the lower ID on a tie (within 1e-9 m).
    static func desk(for chair: PlacedItem, among desks: [PlacedItem]) -> PlacedItem? {
        if let zone = chair.zoneID {
            let inZone = desks.filter { $0.zoneID == zone }
            if inZone.count == 1 { return inZone[0] }
        }
        return desks.map { (desk: $0, distance: seatLine(of: $0, for: chair).distance(to: chair.position)) }
            .min {
                $0.distance < $1.distance - 1e-9 || (abs($0.distance - $1.distance) <= 1e-9 && $0.desk.id < $1.desk.id)
            }?.desk
    }

    /// Where `chair`'s center stands when it is pulled up to `desk`: the desk's front edge (its chair side, as
    /// `AccessPoint` reads it) moved forward by half the chair's depth, and shortened at each end by half the chair's
    /// width, down to its midpoint when the desk is no wider than the chair.
    public static func seatLine(of desk: PlacedItem, for chair: PlacedItem) -> Segment {
        let box = desk.footprint
        let front = box.frontEdge
        let out = box.forward * (chair.size.depth / 2)
        let length = front.length
        let inset = chair.size.width / 2
        guard length > 2 * inset else { return Segment(a: front.midpoint + out, b: front.midpoint + out) }
        let along = front.direction * inset
        return Segment(a: front.a + along + out, b: front.b - along + out)
    }
}

extension DeskChairAtDeskRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "chairDistance", unit: .meters, ideal: c.deskChairDistanceIdeal,
                acceptable: c.deskChairDistanceAcceptable,
                constants: ["deskChairDistanceIdeal", "deskChairDistanceAcceptable"]),
            RuleThreshold(
                key: "chairAngle", unit: .degrees, ideal: c.deskChairAngleIdeal, acceptable: c.deskChairAngleAcceptable,
                constants: ["deskChairAngleIdeal", "deskChairAngleAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        ["deskChairDistanceIdeal", "deskChairDistanceAcceptable", "deskChairAngleIdeal", "deskChairAngleAcceptable"]
    }
}
