import Foundation

/// The ranges one kind of measurement is judged against, as data: what a rule declares for each measurement key.
///
/// `ideal` and `acceptable` are the ranges a finding's measurement with this key carries (`nil` when it carries none,
/// or when the range depends on the layout, as a nightstand's reach toward the bed's foot does), and `constants` names
/// the `RuleConstants` properties they come from. `knee` is the middle point of a two-tier threshold (`SoftScore.Knee`),
/// `nil` for a single ramp. Ranges encode as `RuleMeasurement`'s do: `{"min": …, "max": …}`, an
/// open end left out.
public struct RuleThreshold: Codable, Sendable, Equatable {
    public var key: String
    public var unit: RuleMeasurement.Unit
    public var ideal: ClosedRange<Double>?
    public var acceptable: ClosedRange<Double>?
    public var knee: SoftScore.Knee?
    public var constants: [String]

    public init(
        key: String, unit: RuleMeasurement.Unit, ideal: ClosedRange<Double>? = nil,
        acceptable: ClosedRange<Double>? = nil, knee: SoftScore.Knee? = nil, constants: [String] = []
    ) {
        self.key = key
        self.unit = unit
        self.ideal = ideal
        self.acceptable = acceptable
        self.knee = knee
        self.constants = constants
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case unit
        case ideal
        case acceptable
        case knee
        case constants
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        unit = try container.decode(RuleMeasurement.Unit.self, forKey: .unit)
        ideal = try container.decodeIfPresent(RuleMeasurement.Bounds.self, forKey: .ideal)?.range
        acceptable = try container.decodeIfPresent(RuleMeasurement.Bounds.self, forKey: .acceptable)?.range
        knee = try container.decodeIfPresent(SoftScore.Knee.self, forKey: .knee)
        constants = try container.decode([String].self, forKey: .constants)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(unit, forKey: .unit)
        try container.encodeIfPresent(ideal.map(RuleMeasurement.Bounds.init), forKey: .ideal)
        try container.encodeIfPresent(acceptable.map(RuleMeasurement.Bounds.init), forKey: .acceptable)
        try container.encodeIfPresent(knee, forKey: .knee)
        try container.encode(constants, forKey: .constants)
    }
}

/// The `RuleConstants` properties `RuleContext` reads on a rule's behalf, for the rules' `constantsRead`.
enum ContextConstants {
    /// Which doors and passages are entries: those a person walks through (decision 631).
    static let entries = ["walkableSillMaximum"]
    /// A sweep from an item's edge (`clearDistance`, `wallDistance`).
    static let sweeps = ["containmentTolerance", "sweepEndInsetShare", "sweepEndInsetMaximum"]
    /// The access points: where they stand, their use zones, a narrow bed's side, which a sweep chooses, and the bench at
    /// a bed's foot, which has none.
    static let accessPoints =
        ["accessPointOffset", "accessZoneDepth", "wideBedWidth"] + sweeps + FootBench.constantsRead
    /// A route from an entry to an access point: the field, both stages of reaching an item, and the access points.
    static let routes = ["gridCellSize", "minimumPassageWidth", "sidleWidth"] + entries + accessPoints
    /// `RuleContext.wall(behind:)`.
    static let wallBehind = ["containmentTolerance", "contactGrazingAngle"]
}
