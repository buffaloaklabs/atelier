import Foundation

/// Every conversation, media and sleeping zone declares a focal point that exists. Pass or fail per zone.
public struct FocalPointDefinedRule: DesignRule {
    public let id: RuleID = "focalPointDefined"
    public let name = "Focal point defined"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "A seating or sleeping area reads as composed when it is arranged around one thing: a fireplace, a TV, a view "
        + "or the bed itself."

    /// The zones judged.
    static let purposes: Set<ZonePurpose> = [.conversation, .media, .sleeping]

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let zones = context.layout.zones.filter { Self.purposes.contains($0.purpose) }
        guard !zones.isEmpty else { return [notApplicable("No conversation, media or sleeping zone.")] }
        return zones.map { zone in
            let defined = context.focalPosition(of: zone) != nil
            return judged(
                defined,
                defined
                    ? "Zone '\(zone.id)' is arranged around its focal point."
                    : "Zone '\(zone.id)' (\(zone.purpose.rawValue)) has no focal point.",
                itemIDs: context.items(in: zone).map(\.id))
        }
    }
}

extension FocalPointDefinedRule {
    public func thresholds(_ _: RuleConstants) -> [RuleThreshold] {
        []
    }

    public var constantsRead: [String] {
        []
    }
}
