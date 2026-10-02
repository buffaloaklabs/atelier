import Foundation

/// A design rule's identifier. The IDs are spec section 6's, such as `containment` or `coffeeTableGap`.
public struct RuleID: RawRepresentable, Codable, Hashable, Sendable, ExpressibleByStringLiteral,
    CustomStringConvertible
{
    public var rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(stringLiteral value: String) {
        self.rawValue = value
    }

    public init(from decoder: any Decoder) throws {
        self.rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public var description: String {
        rawValue
    }
}

/// How much a rule matters. A layout is valid only when every hard rule passes; a soft rule's score counts toward the
/// soft score with its weight. Encodes as `{"type": "hard"}` or `{"type": "soft", "weight": 2}`.
public enum Severity: Codable, Sendable, Equatable {
    case hard
    case soft(weight: Double)

    /// The soft weight, or `nil` for a hard rule.
    public var weight: Double? {
        if case .soft(let weight) = self { return weight }
        return nil
    }

    private enum CodingKeys: String, CodingKey {
        case type
        case weight
    }

    private enum Tag: String, Codable {
        case hard
        case soft
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .hard: self = .hard
        case .soft: self = .soft(weight: try container.decode(Double.self, forKey: .weight))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .hard:
            try container.encode(Tag.hard, forKey: .type)
        case .soft(let weight):
            try container.encode(Tag.soft, forKey: .type)
            try container.encode(weight, forKey: .weight)
        }
    }
}

/// One deterministic check of a layout in its room (spec section 6).
///
/// A rule returns at least one finding: one per thing it checked (an item, a pair, a door, a zone), or a single
/// `notApplicable` finding when there is nothing for it to check.
public protocol DesignRule: Sendable {
    var id: RuleID { get }
    /// A short name for people, such as "Door swing clear".
    var name: String { get }
    var severity: Severity { get }
    /// Why the rule exists, in a sentence or two a designer would recognize.
    var rationale: String { get }
    func evaluate(_ context: RuleContext) -> [RuleFinding]
    /// One threshold per measurement key the rule uses, with the ranges `constants` gives it.
    func thresholds(_ constants: RuleConstants) -> [RuleThreshold]
    /// Every `RuleConstants` property the rule's findings depend on, including those it reaches through `RuleContext`
    /// (`ContextConstants`), by name.
    var constantsRead: [String] { get }
}

extension DesignRule {
    /// A finding of this rule, carrying its ID and severity.
    func finding(
        _ status: RuleFinding.Status,
        _ message: String,
        itemIDs: [String] = [],
        openingIDs: [String] = [],
        featureIDs: [String] = [],
        measurements: [RuleMeasurement] = [],
        score: Double? = nil,
        overlays: [Overlay] = []
    ) -> RuleFinding {
        RuleFinding(
            ruleID: id, status: status, severity: severity, itemIDs: itemIDs, openingIDs: openingIDs,
            featureIDs: featureIDs, measurements: measurements, score: score, message: message, overlays: overlays)
    }

    /// The single finding of a rule with nothing to check.
    func notApplicable(_ message: String) -> RuleFinding {
        finding(.notApplicable, message)
    }
}

/// A length for a person: feet and inches, as every message shows it.
func feetAndInches(_ meters: Double) -> String {
    Length.feetAndInches(meters)
}
