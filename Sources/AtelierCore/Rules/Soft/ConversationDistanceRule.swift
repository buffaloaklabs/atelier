import Foundation

/// Seats in one conversation or media zone that turn toward each other are 1.2–2.1 m apart, center to center.
///
/// A pair counts when the seats' facings differ by at least 45° (facing each other or set at an angle) and each seat
/// faces within 90° of the direction to the other. Seats side by side facing the same way, or turned away from each
/// other, are not conversation partners and are not measured.
public struct ConversationDistanceRule: DesignRule {
    public let id: RuleID = "conversationDistance"
    public let name = "Conversation distance"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "People talk comfortably with 1.2 to 2.1 meters between their seats; much farther means raising voices, and "
        + "the group stops feeling like one."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        var findings: [RuleFinding] = []
        for zone in context.layout.zones where zone.purpose == .conversation || zone.purpose == .media {
            let seats = context.loungeSeats(in: zone)
            for (index, first) in seats.enumerated() {
                for second in seats[(index + 1)...] {
                    let a = first.footprint
                    let b = second.footprint
                    let turn = acos(min(max(a.forward.dot(b.forward), -1), 1)) * 180 / .pi
                    guard turn >= constants.conversationFacingAngle else { continue }
                    // Each must face within 90° of the other; seats back to back do not converse.
                    let across = b.frontEdge.midpoint - a.frontEdge.midpoint
                    guard a.forward.dot(across) > 0, b.forward.dot(-across) > 0 else { continue }
                    let distance = first.position.distance(to: second.position)
                    let measurement = RuleMeasurement(
                        key: "distance", name: "distance between seat centers", value: distance, unit: .meters,
                        ideal: constants.conversationDistanceIdeal, acceptable: constants.conversationDistanceAcceptable
                    )
                    findings.append(
                        scored(
                            "\(first.name) and \(second.name) are \(measurement.described) apart.",
                            itemIDs: [first.id, second.id], measurements: [measurement],
                            overlays: [
                                Overlay(
                                    .segment(Segment(a: first.position, b: second.position)),
                                    kind: .measurement)
                            ]))
                }
            }
        }
        return findings.isEmpty
            ? [notApplicable("No seats face each other in a conversation or media zone.")] : findings
    }
}

extension ConversationDistanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "distance", unit: .meters, ideal: c.conversationDistanceIdeal,
                acceptable: c.conversationDistanceAcceptable,
                constants: ["conversationDistanceIdeal", "conversationDistanceAcceptable"])
        ]
    }

    public var constantsRead: [String] {
        ["conversationDistanceIdeal", "conversationDistanceAcceptable", "conversationFacingAngle"]
    }
}
