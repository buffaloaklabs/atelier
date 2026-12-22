import Foundation

/// A finding the owner has chosen to ignore in one layout, and what it was when they did (decisions 1402 and 1403).
///
/// `identity` names the finding (decision 1400). The hit set, `acceptedItemIDs` and `acceptedOpeningIDs`, is what stood
/// in the way when it was ignored, for a rule whose policy reads those IDs as `.accepted`; a later finding naming
/// anything outside it is not covered, and so is one with a problem that `problems` lacks. `value` and `score` are what
/// a later finding is held to. An ignore that matches no finding is inert, never an error: the room or the layout may
/// have changed under it.
public struct IgnoredFinding: Codable, Sendable, Equatable {
    /// The longest note an ignore keeps, in characters.
    public static let maximumNoteLength = 500

    public var identity: FindingIdentity
    /// The item IDs the finding named when ignored, sorted, for a rule that reads them as a hit set; else empty. JSON
    /// carries it only when not empty.
    public var acceptedItemIDs: [String]
    /// The opening IDs the finding named when ignored, sorted, for a rule that reads them as a hit set; else empty. JSON
    /// carries it only when not empty.
    public var acceptedOpeningIDs: [String]
    /// What was wrong when ignored, for a rule whose findings can report several problems (`FindingProblems`), as stable
    /// words, sorted; else empty. JSON carries it only when not empty.
    public var problems: [String]
    /// The value of the measurement keyed `identity.key`, the one furthest outside its range among several; `nil` with
    /// the key `""`, or for a finding that measured nothing.
    public var value: Double?
    /// `value`'s unit; `nil` with no value.
    public var unit: RuleMeasurement.Unit?
    /// A soft finding's score when ignored; `nil` for a hard finding.
    public var score: Double?
    public var ignoredAt: Date
    /// The owner's words, trimmed, at most `maximumNoteLength` characters; `nil` when empty. Never put in a prompt.
    public var note: String?

    public init(
        identity: FindingIdentity,
        acceptedItemIDs: [String] = [],
        acceptedOpeningIDs: [String] = [],
        problems: [String] = [],
        value: Double? = nil,
        unit: RuleMeasurement.Unit? = nil,
        score: Double? = nil,
        ignoredAt: Date,
        note: String? = nil
    ) {
        self.identity = identity
        self.acceptedItemIDs = acceptedItemIDs
        self.acceptedOpeningIDs = acceptedOpeningIDs
        self.problems = problems
        self.value = value
        self.unit = unit
        self.score = score
        self.ignoredAt = ignoredAt
        self.note = note
    }

    /// An ignore of `finding`, whose identity in its report is `identity` and whose problems in its layout are
    /// `problems` (`FindingProblems.problems(of:identity:in:layout:)`; one left out brings the finding straight back),
    /// made at `date`, with `note` trimmed and cut to `maximumNoteLength` characters. `nil` when the finding cannot be
    /// ignored (`RuleFinding.canBeIgnored`, decision 1402), when `identity` names another rule, or when its rule has no
    /// policy.
    public init?(
        _ finding: RuleFinding, identity: FindingIdentity, problems: [FindingProblem] = [], note: String?, at date: Date
    ) {
        guard finding.canBeIgnored, identity.ruleID == finding.ruleID,
            let policy = FindingIdentityPolicy.policy(for: identity.ruleID, key: identity.key)
        else { return nil }
        var value: Double?
        var unit: RuleMeasurement.Unit?
        // `lightingLayers` keeps its key with no lamp to measure to.
        let measuresNothing = identity.ruleID == "lightingLayers" && finding.measurements.isEmpty
        if !identity.key.isEmpty && !measuresNothing {
            guard let measurement = Self.furthestOutside(finding.measurements.filter { $0.key == identity.key })
            else { return nil }
            value = measurement.value
            unit = measurement.unit
        }
        let items: [String] =
            switch policy.items {
            case .all(.accepted): finding.itemIDs.sorted()
            case .all, .firstIsSubject: []
            }
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(
            identity: identity,
            acceptedItemIDs: items,
            acceptedOpeningIDs: policy.openings == .accepted ? finding.openingIDs.sorted() : [],
            problems: FindingProblems.words(problems),
            value: value,
            unit: unit,
            score: finding.severity == .hard ? nil : finding.score,
            ignoredAt: date,
            note: trimmed.isEmpty ? nil : String(trimmed.prefix(Self.maximumNoteLength)))
    }

    /// The measurement furthest outside its acceptable range, else furthest outside its ideal range, the first among
    /// equals; `nil` for none.
    private static func furthestOutside(_ measurements: [RuleMeasurement]) -> RuleMeasurement? {
        func distance(_ value: Double, from range: ClosedRange<Double>?) -> Double {
            guard let range else { return 0 }
            return max(range.lowerBound - value, value - range.upperBound, 0)
        }
        var best: (measurement: RuleMeasurement, outside: Double, outsideIdeal: Double)?
        for measurement in measurements {
            let outside = distance(measurement.value, from: measurement.acceptable)
            let outsideIdeal = distance(measurement.value, from: measurement.ideal)
            if let current = best,
                outside < current.outside || (outside == current.outside && outsideIdeal <= current.outsideIdeal)
            {
                continue
            }
            best = (measurement, outside, outsideIdeal)
        }
        return best?.measurement
    }

    private enum CodingKeys: String, CodingKey {
        case identity
        case acceptedItemIDs
        case acceptedOpeningIDs
        case problems
        case value
        case unit
        case score
        case ignoredAt
        case note
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.identity = try container.decode(FindingIdentity.self, forKey: .identity)
        self.acceptedItemIDs = try container.decodeIfPresent([String].self, forKey: .acceptedItemIDs) ?? []
        self.acceptedOpeningIDs = try container.decodeIfPresent([String].self, forKey: .acceptedOpeningIDs) ?? []
        self.problems = try container.decodeIfPresent([String].self, forKey: .problems) ?? []
        self.value = try container.decodeIfPresent(Double.self, forKey: .value)
        self.unit = try container.decodeIfPresent(RuleMeasurement.Unit.self, forKey: .unit)
        self.score = try container.decodeIfPresent(Double.self, forKey: .score)
        self.ignoredAt = try container.decode(Date.self, forKey: .ignoredAt)
        self.note = try container.decodeIfPresent(String.self, forKey: .note)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(identity, forKey: .identity)
        if !acceptedItemIDs.isEmpty { try container.encode(acceptedItemIDs, forKey: .acceptedItemIDs) }
        if !acceptedOpeningIDs.isEmpty { try container.encode(acceptedOpeningIDs, forKey: .acceptedOpeningIDs) }
        if !problems.isEmpty { try container.encode(problems, forKey: .problems) }
        try container.encodeIfPresent(value, forKey: .value)
        try container.encodeIfPresent(unit, forKey: .unit)
        try container.encodeIfPresent(score, forKey: .score)
        try container.encode(ignoredAt, forKey: .ignoredAt)
        try container.encodeIfPresent(note, forKey: .note)
    }

    /// Problems with this ignore, under `path`: a rule with no policy, an empty closet ID, a list not sorted, a negative
    /// occurrence, a non-finite value or score, a value without a unit, a note too long. An ID that names nothing is not
    /// one.
    func check(at path: String, into issues: inout IssueList) {
        if FindingIdentityPolicy.policy(for: identity.ruleID, key: identity.key) == nil {
            issues.add("\(path)/identity/ruleID", "is '\(identity.ruleID)', a rule no finding can be ignored under")
        }
        for (name, ids) in [
            ("identity/itemIDs", identity.itemIDs), ("identity/openingIDs", identity.openingIDs),
            ("identity/featureIDs", identity.featureIDs), ("acceptedItemIDs", acceptedItemIDs),
            ("acceptedOpeningIDs", acceptedOpeningIDs), ("problems", problems),
        ] where ids != ids.sorted() {
            issues.add("\(path)/\(name)", "is not sorted")
        }
        if let closetID = identity.closetID { issues.checkID(closetID, at: "\(path)/identity/closetID") }
        if identity.occurrence < 0 {
            issues.add("\(path)/identity/occurrence", "is \(identity.occurrence); it must be at least 0")
        }
        if let value {
            issues.checkFinite(value, at: "\(path)/value")
            if unit == nil { issues.add("\(path)/unit", "is missing; a value needs its unit") }
        }
        if let score { issues.checkFinite(score, at: "\(path)/score") }
        if let note, note.count > Self.maximumNoteLength {
            issues.add("\(path)/note", "is \(note.count) characters; at most \(Self.maximumNoteLength) are kept")
        }
    }
}

extension RuleFinding {
    /// Whether the owner may ignore this finding (decision 1402): it is applicable, every measurement came out finite,
    /// and it loses something, a hard failure or a soft finding scoring under 1 (failing, marked down or deferred). A
    /// finding already `ignored` can be ignored again, with another note (decision 1404).
    /// `passageConnectivity`'s "the room has no door or passage", which names no opening and measures nothing, never
    /// can: no layout can accept it.
    public var canBeIgnored: Bool {
        guard status != .notApplicable, measurements.allSatisfy(\.isMeasured) else { return false }
        if ruleID == "passageConnectivity" && openingIDs.isEmpty && measurements.isEmpty { return false }
        switch severity {
        case .hard: return status == .fail || status == .ignored
        case .soft: return (score ?? 1) < 1
        }
    }
}

extension Layout {
    /// The version that first holds `ignoredFindings` (decision 1403).
    public static let ignoredFindingsSchemaVersion = 8

    /// This layout without ignored findings, at the version that holds it (decision 1403).
    public func withoutIgnoredFindings() -> Layout {
        var copy = self
        copy.ignoredFindings = nil
        if copy.schemaVersion >= 1 && copy.schemaVersion <= Layout.currentSchemaVersion {
            copy.schemaVersion = copy.lowestSchemaVersion
        }
        return copy
    }
}
