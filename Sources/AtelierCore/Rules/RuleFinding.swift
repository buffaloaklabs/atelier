import Foundation

/// One measured value with the ranges a rule allows, such as a clear width of 0.52 m against an acceptable 0.61 m or
/// more.
///
/// Values are rounded to 0.1 mm (or 0.0001 degree or ratio) so reports are stable and readable. A one-sided range uses
/// `.infinity` for its open end; JSON leaves that end out (`{"min": 0.61}`).
///
/// `key` names the kind of measurement for machines, such as `overlap` or `walkwayWidth`: the same in every finding of
/// its rule and free of IDs, so `(ruleID, key)` names one kind and `DesignRule.thresholds(_:)` lists its ranges. The
/// IDs stay on the finding and in `name`, the text for people.
public struct RuleMeasurement: Codable, Sendable, Equatable {
    public enum Unit: String, Codable, Sendable {
        case meters
        case degrees
        case ratio
    }

    /// A stable machine key for the kind of measurement; empty in a report written before keys existed.
    public var key: String
    public var name: String
    public var value: Double
    public var unit: Unit
    public var ideal: ClosedRange<Double>?
    public var acceptable: ClosedRange<Double>?
    /// The middle point of a two-tier threshold, between `ideal` and the edge of `acceptable` (`SoftScore.Knee`); `nil`
    /// for a single linear ramp. JSON carries `knee` only when there is one, so a report without knees encodes as it did
    /// before they existed.
    public var knee: SoftScore.Knee?
    /// Whether the value came out finite. A NaN or infinite value is stored as 0 with this `false`, and the finding
    /// holding it fails (see `RuleFinding.init`). JSON carries `"unmeasured": true` only in that case.
    public var isMeasured: Bool

    public init(
        key: String,
        name: String,
        value: Double,
        unit: Unit,
        ideal: ClosedRange<Double>? = nil,
        acceptable: ClosedRange<Double>? = nil,
        knee: SoftScore.Knee? = nil
    ) {
        self.key = key
        self.name = name
        self.isMeasured = value.isFinite
        self.value = value.isFinite ? roundedForReport(value) : 0
        self.unit = unit
        self.ideal = ideal
        self.acceptable = acceptable
        self.knee = knee
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case name
        case value
        case unit
        case ideal
        case acceptable
        case knee
        case unmeasured
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.key = try container.decodeIfPresent(String.self, forKey: .key) ?? ""
        self.name = try container.decode(String.self, forKey: .name)
        self.value = try container.decode(Double.self, forKey: .value)
        self.unit = try container.decode(Unit.self, forKey: .unit)
        self.ideal = try container.decodeIfPresent(Bounds.self, forKey: .ideal)?.range
        self.acceptable = try container.decodeIfPresent(Bounds.self, forKey: .acceptable)?.range
        self.knee = try container.decodeIfPresent(SoftScore.Knee.self, forKey: .knee)
        self.isMeasured = !(try container.decodeIfPresent(Bool.self, forKey: .unmeasured) ?? false)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(key, forKey: .key)
        try container.encode(name, forKey: .name)
        try container.encode(value, forKey: .value)
        try container.encode(unit, forKey: .unit)
        try container.encodeIfPresent(ideal.map(Bounds.init), forKey: .ideal)
        try container.encodeIfPresent(acceptable.map(Bounds.init), forKey: .acceptable)
        try container.encodeIfPresent(knee, forKey: .knee)
        if !isMeasured { try container.encode(true, forKey: .unmeasured) }
    }

    /// A range as JSON: `min` and `max`, each left out when unbounded.
    struct Bounds: Codable {
        var min: Double?
        var max: Double?

        init(_ range: ClosedRange<Double>) {
            self.min = range.lowerBound.isFinite ? range.lowerBound : nil
            self.max = range.upperBound.isFinite ? range.upperBound : nil
        }

        var range: ClosedRange<Double> {
            (min ?? -.infinity)...(max ?? .infinity)
        }
    }
}

/// Geometry a rule wants drawn on the plan: the zone it checked, a walkway, or what broke it.
public struct Overlay: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        /// An area the rule keeps clear, such as a door's approach.
        case clearance
        /// Something that breaks the rule, drawn in red.
        case violation
        /// A route a person walks.
        case walkway
        /// A distance the rule measured.
        case measurement
    }

    public enum Geometry: Sendable, Equatable {
        case shape(ConvexShape)
        /// An open polyline, or a closed outline when it describes an area.
        case path([Vec2])
        case segment(Segment)
    }

    public var kind: Kind
    public var geometry: Geometry
    /// Text the plan prints beside the overlay, such as a measured width at a walkway's narrowest point.
    public var label: String?

    /// The overlay with its coordinates rounded to 0.1 mm.
    public init(_ geometry: Geometry, kind: Kind, label: String? = nil) {
        self.kind = kind
        self.label = label
        switch geometry {
        case .shape(let shape): self.geometry = .shape(ConvexShape(vertices: shape.vertices.map(roundedForReport)))
        case .path(let points): self.geometry = .path(points.map(roundedForReport))
        case .segment(let segment):
            self.geometry = .segment(Segment(a: roundedForReport(segment.a), b: roundedForReport(segment.b)))
        }
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case type
        case vertices
        case points
        case a
        case b
        case label
    }

    private enum Tag: String, Codable {
        case shape
        case path
        case segment
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try container.decode(Kind.self, forKey: .kind)
        switch try container.decode(Tag.self, forKey: .type) {
        case .shape: self.geometry = .shape(ConvexShape(vertices: try container.decode([Vec2].self, forKey: .vertices)))
        case .path: self.geometry = .path(try container.decode([Vec2].self, forKey: .points))
        case .segment:
            self.geometry = .segment(
                Segment(a: try container.decode(Vec2.self, forKey: .a), b: try container.decode(Vec2.self, forKey: .b)))
        }
        self.label = try container.decodeIfPresent(String.self, forKey: .label)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        switch geometry {
        case .shape(let shape):
            try container.encode(Tag.shape, forKey: .type)
            try container.encode(shape.vertices, forKey: .vertices)
        case .path(let points):
            try container.encode(Tag.path, forKey: .type)
            try container.encode(points, forKey: .points)
        case .segment(let segment):
            try container.encode(Tag.segment, forKey: .type)
            try container.encode(segment.a, forKey: .a)
            try container.encode(segment.b, forKey: .b)
        }
        try container.encodeIfPresent(label, forKey: .label)
    }
}

/// What one rule found about one thing it checked.
public struct RuleFinding: Codable, Sendable, Equatable {
    /// A soft finding passes while its measurements are inside their acceptable ranges, that is while its score is
    /// above zero.
    public enum Status: String, Codable, Sendable {
        case pass
        case fail
        case notApplicable
        /// Under a design profile, a soft finding left to the profile's tendency that covers the same ground
        /// (`Deferral`). It keeps its measurements, score and message, is not a failure, and adds nothing to the soft
        /// score. Only an evaluation with a profile reports it.
        case deferred
        /// A finding the owner ignored in this layout, no worse than when they did (`IgnoredFindings`, decision 1405). It
        /// keeps its measurements, score and message, is not a failure, and adds nothing to the soft score.
        case ignored
    }

    public var ruleID: RuleID
    /// The closet whose items the finding is about, set where a closet's findings join the room's report
    /// (`ClosetEvaluation`); `nil` for the room's own. JSON carries it only when set.
    public var closetID: String?
    public var status: Status
    public var severity: Severity
    public var itemIDs: [String]
    public var openingIDs: [String]
    public var featureIDs: [String]
    public var measurements: [RuleMeasurement]
    /// In 0…1 for an applicable soft finding; `nil` for hard and not-applicable findings.
    public var score: Double?
    public var message: String
    public var overlays: [Overlay]

    public init(
        ruleID: RuleID,
        status: Status,
        severity: Severity,
        itemIDs: [String] = [],
        openingIDs: [String] = [],
        featureIDs: [String] = [],
        measurements: [RuleMeasurement] = [],
        score: Double? = nil,
        message: String,
        overlays: [Overlay] = []
    ) {
        // A measurement that came out non-finite fails the finding and is never scored.
        let unmeasured = measurements.filter { !$0.isMeasured }.map(\.name)
        var status = status
        var score = score
        var message = message
        if !unmeasured.isEmpty && status != .notApplicable {
            status = .fail
            score = severity == .hard ? nil : 0
            message += " Could not measure \(unmeasured.joined(separator: ", "))."
        }
        self.ruleID = ruleID
        self.status = status
        self.severity = severity
        self.itemIDs = itemIDs
        self.openingIDs = openingIDs
        self.featureIDs = featureIDs
        self.measurements = measurements
        self.score = score.map(roundedForReport)
        self.message = message
        self.overlays = overlays
    }
}

/// `value` rounded to four decimals. Measurements never pass a non-finite value here (see `RuleMeasurement.isMeasured`);
/// for coordinates and scores, infinities clamp to ±1,000,000 and NaN becomes 0 so every report encodes as JSON.
func roundedForReport(_ value: Double) -> Double {
    guard !value.isNaN else { return 0 }
    let clamped = min(max(value, -1_000_000), 1_000_000)
    let rounded = (clamped * 10_000).rounded() / 10_000
    return rounded == 0 ? 0 : rounded
}

func roundedForReport(_ point: Vec2) -> Vec2 {
    Vec2(x: roundedForReport(point.x), z: roundedForReport(point.z))
}
