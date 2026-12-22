import Foundation

/// Which finding of a report a person means, stable while the layout around it changes (decisions 1400 and 1401).
///
/// It is the finding's rule, its telling measurement's key and the IDs of its subject: what the finding is about, as
/// `FindingIdentityPolicy` reads each rule's IDs, never what happens to be in the way right now. A door swing's subject
/// is its door, not the chair in the swing, so moving the chair leaves the identity as it was. `occurrence` tells apart
/// findings of one rule about the same subject, such as a wide bed's two sides.
public struct FindingIdentity: Codable, Sendable, Hashable {
    public var ruleID: RuleID
    /// The telling measurement's key (`RuleFinding.tellingMeasurement`); `""` for a finding with no measurement. Always
    /// `lampDistance` for `lightingLayers`, whose finding measures nothing while the room has no lamp, so adding one
    /// leaves the identity as it was.
    public var key: String
    /// The subject's item IDs, sorted.
    public var itemIDs: [String]
    /// The subject's opening IDs, sorted.
    public var openingIDs: [String]
    /// The subject's feature IDs, sorted.
    public var featureIDs: [String]
    /// The closet the finding is about (`RuleFinding.closetID`), `nil` for the room's own findings: the same rule about
    /// the room and about closet-1 is two identities, and an ignore of one never covers the other. JSON carries it only
    /// when set.
    public var closetID: String?
    /// The finding's place, from 0, among the earlier findings of its report whose rule, closet and subject IDs are the
    /// same, whatever their key. JSON carries it only when above 0.
    public var occurrence: Int

    public init(
        ruleID: RuleID, key: String, itemIDs: [String], openingIDs: [String], featureIDs: [String],
        closetID: String? = nil, occurrence: Int = 0
    ) {
        self.ruleID = ruleID
        self.key = key
        self.itemIDs = itemIDs
        self.openingIDs = openingIDs
        self.featureIDs = featureIDs
        self.closetID = closetID
        self.occurrence = occurrence
    }

    /// The subject's IDs: items, then openings, then features; empty for a finding about the whole layout. A closet's ID
    /// is not among them.
    public var subjectIDs: [String] { itemIDs + openingIDs + featureIDs }

    /// What the finding is about, for a person: the subject's IDs, "door-1"; with a closet, its ID first, "closet-1 ·
    /// shoe-rack-1", or alone with no subject; `nil` for the room's whole layout.
    public var subjectText: String? {
        let parts = [closetID, subjectIDs.isEmpty ? nil : subjectIDs.joined(separator: ", ")].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The identity of `finding` at occurrence 0: `nil` when it is not applicable or its rule has no policy.
    public init?(subjectOf finding: RuleFinding) {
        guard finding.status != .notApplicable else { return nil }
        let key =
            finding.ruleID == "lightingLayers" ? "lampDistance" : finding.tellingMeasurement?.key ?? ""
        guard let policy = FindingIdentityPolicy.policy(for: finding.ruleID, key: key) else { return nil }
        let items: [String]
        switch policy.items {
        case .all(let reading): items = reading == .subject ? finding.itemIDs : []
        case .firstIsSubject: items = Array(finding.itemIDs.prefix(1))
        }
        self.init(
            ruleID: finding.ruleID, key: key, itemIDs: items.sorted(),
            openingIDs: policy.openings == .subject ? finding.openingIDs.sorted() : [],
            featureIDs: policy.features == .subject ? finding.featureIDs.sorted() : [], closetID: finding.closetID)
    }

    private enum CodingKeys: String, CodingKey {
        case ruleID
        case key
        case itemIDs
        case openingIDs
        case featureIDs
        case closetID
        case occurrence
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.ruleID = try container.decode(RuleID.self, forKey: .ruleID)
        self.key = try container.decode(String.self, forKey: .key)
        self.itemIDs = try container.decode([String].self, forKey: .itemIDs)
        self.openingIDs = try container.decode([String].self, forKey: .openingIDs)
        self.featureIDs = try container.decode([String].self, forKey: .featureIDs)
        self.closetID = try container.decodeIfPresent(String.self, forKey: .closetID)
        self.occurrence = try container.decodeIfPresent(Int.self, forKey: .occurrence) ?? 0
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ruleID, forKey: .ruleID)
        try container.encode(key, forKey: .key)
        try container.encode(itemIDs, forKey: .itemIDs)
        try container.encode(openingIDs, forKey: .openingIDs)
        try container.encode(featureIDs, forKey: .featureIDs)
        try container.encodeIfPresent(closetID, forKey: .closetID)
        if occurrence > 0 { try container.encode(occurrence, forKey: .occurrence) }
    }
}

/// How one rule's findings are identified: which of their IDs are the subject, matched exactly; which are a hit set,
/// what is in the way now, which a later check holds to what was accepted; and which are not read (decision 1400).
public struct FindingIdentityPolicy: Sendable, Equatable {
    public enum Reading: Sendable, Equatable {
        /// Part of the identity, matched exactly.
        case subject
        /// Left out of the identity; the IDs a finding names must stay within those accepted with it.
        case accepted
        /// Left out of the identity and never compared.
        case unread
    }

    public enum Items: Sendable, Equatable {
        /// Every item ID is read the same way.
        case all(Reading)
        /// The first item ID is the subject, such as a desk with its chair after it, and the rest are not read.
        case firstIsSubject
    }

    public var items: Items
    public var openings: Reading
    public var features: Reading

    /// A list a rule's findings never fill is read as `.subject`, so an ID a rule starts naming later changes the
    /// identity rather than going unseen.
    public init(items: Items = .all(.subject), openings: Reading = .subject, features: Reading = .subject) {
        self.items = items
        self.openings = openings
        self.features = features
    }

    /// The policy for `ruleID`'s findings whose telling key is `key`, which matters only for `furnitureScale`'s
    /// `floorCoverage`, a finding that names every floor item; `nil` for a rule the standard catalog does not hold.
    public static func policy(for ruleID: RuleID, key: String) -> FindingIdentityPolicy? {
        switch ruleID.rawValue {
        case "fixedFeatureClear", "fireplaceClear":
            FindingIdentityPolicy(items: .all(.accepted))
        case "doorSwingClear", "doorApproachClear", "doorwayUncrowded", "doorClearDepth", "windowBlocking":
            FindingIdentityPolicy(items: .all(.accepted))
        case "passageConnectivity":
            // The access point's item, with `occurrence` for a wide bed's two sides; the entries it cannot be reached
            // from are the hit set.
            FindingIdentityPolicy(openings: .accepted)
        case "routeAvoidsSeating", "groupOpensToEntry", "sofaBackToEntry":
            // The route's openings, and the nearest entry when no main entry is set, come and go.
            FindingIdentityPolicy(openings: .unread)
        case "furnitureScale":
            key == "floorCoverage" ? FindingIdentityPolicy(items: .all(.unread)) : FindingIdentityPolicy()
        case "lightingLayers":
            FindingIdentityPolicy(items: .all(.accepted))
        case "deskChairClearance", "diningClearance", "pendantHeadClearance":
            // The desk, table or light first; the chairs in reach or what the light hangs over after it.
            FindingIdentityPolicy(items: .firstIsSubject)
        case "containment", "noOverlap", "surfaceSupported", "primaryWalkway", "coffeeTableGap", "seatSidesClear",
            "conversationDistance", "tvViewingDistance", "seatingFacesFocal", "seatFacesRoom", "focalPointDefined",
            "bedSideAccess", "nightstandPairing", "rugSizing", "wallAnchoring", "frontIsOpen", "alignment", "balance",
            "deadZone", "deskGlare", "deskChairAtDesk", "ceilingLightCentered":
            FindingIdentityPolicy()
        default:
            nil
        }
    }
}

extension RuleFinding {
    /// The measurement that tells most about the finding: the first outside its acceptable range, else the
    /// lowest-scoring of those with both an ideal and an acceptable range, else the first; `nil` with none. Its key is
    /// the finding's identity's key (decision 1400).
    public var tellingMeasurement: RuleMeasurement? {
        let outside = measurements.first { measurement in
            measurement.acceptable.map { !$0.contains(measurement.value) } ?? false
        }
        if let outside { return outside }
        var lowest: (measurement: RuleMeasurement, score: Double)?
        for measurement in measurements {
            guard let ideal = measurement.ideal, let acceptable = measurement.acceptable else { continue }
            let score = SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable, knee: measurement.knee)
            if lowest.map({ score < $0.score }) ?? true { lowest = (measurement, score) }
        }
        return lowest?.measurement ?? measurements.first
    }
}

extension RuleReport {
    /// One identity per finding, in the order of `findings`; `nil` for a finding that is not applicable or whose rule
    /// has no policy. Within the report every identity is distinct (decision 1401).
    public var findingIdentities: [FindingIdentity?] { Self.identities(of: findings) }

    /// `findingIdentities` of `findings`, in a report's order. Occurrences count within a rule, so one rule's findings,
    /// or the first of them, get the identities they have in the whole report.
    static func identities(of findings: [RuleFinding]) -> [FindingIdentity?] {
        var seen: [FindingIdentity: Int] = [:]
        return findings.map { finding in
            guard var identity = FindingIdentity(subjectOf: finding) else { return nil }
            // Occurrences count by rule, closet and subject alone, so a finding of the room never moves a closet's, and a
            // later finding's number does not move when an earlier one's key changes.
            var subject = identity
            subject.key = ""
            identity.occurrence = seen[subject, default: 0]
            seen[subject] = identity.occurrence + 1
            return identity
        }
    }

    /// The finding `identity` names in this report, or `nil` when none has it.
    public func finding(_ identity: FindingIdentity) -> RuleFinding? {
        zip(findings, findingIdentities).first { $0.1 == identity }?.0
    }
}
