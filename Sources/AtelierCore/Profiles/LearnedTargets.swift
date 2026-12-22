import Foundation

/// The targets the owner accepted from their own ratings and kept layouts, the proposals they declined, and a history
/// of both: the contract of `learned.json` in the owner's data directory (`Playbook.standardLearnedTargets`).
///
/// The playbook's loader adds each target to the personal profile when the hand-written profile does not target its
/// measure (decision 1240). Nothing else that measures a layout reads this file.
public struct LearnedTargets: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// One accepted target, with the evidence it was accepted on.
    public struct Target: Codable, Sendable, Equatable {
        public var tendency: Tendency
        public var acceptedAt: Date
        /// How many liked and disliked layouts the target was fitted from.
        public var liked: Int
        public var disliked: Int
        /// The types of the rooms those layouts are in.
        public var roomTypes: [RoomType]

        public init(tendency: Tendency, acceptedAt: Date, liked: Int, disliked: Int, roomTypes: [RoomType]) {
            self.tendency = tendency
            self.acceptedAt = acceptedAt
            self.liked = liked
            self.disliked = disliked
            self.roomTypes = roomTypes
        }
    }

    /// One proposal the owner turned down.
    public struct Declined: Codable, Sendable, Equatable {
        public var proposed: Tendency
        /// The measure's liked and disliked samples together when the proposal was declined.
        public var sampleCount: Int
        public var declinedAt: Date

        public init(proposed: Tendency, sampleCount: Int, declinedAt: Date) {
            self.proposed = proposed
            self.sampleCount = sampleCount
            self.declinedAt = declinedAt
        }
    }

    /// One line of the file's own history.
    public struct Change: Codable, Sendable, Equatable {
        public enum Action: String, Codable, Sendable, CaseIterable {
            case accepted
            case removed
            case declined
        }

        public var action: Action
        public var tendency: Tendency
        public var date: Date

        public init(action: Action, tendency: Tendency, date: Date) {
            self.action = action
            self.tendency = tendency
            self.date = date
        }
    }

    public var schemaVersion: Int
    /// The accepted targets, at most one for each measure.
    public var targets: [Target]
    public var declined: [Declined]
    /// Every acceptance, removal and decline, oldest first.
    public var history: [Change]
    /// When the owner last deleted their taste history; absent from the file until they do. A designer result whose
    /// run ended by then is not counted as kept for having stayed in its room (decision 1245), so the deletion lasts.
    public var historyDeletedAt: Date?

    /// No targets, at the current version.
    public init() {
        schemaVersion = LearnedTargets.currentSchemaVersion
        targets = []
        declined = []
        history = []
    }

    /// The accepted target for `measure`, when there is one.
    public func target(_ measure: TendencyMeasure) -> Target? {
        targets.first { $0.tendency.measure == measure }
    }

    /// These targets checked, with every problem reported at once: the schema version, a measure targeted twice, and
    /// each target's bounds as a profile's are checked (`DesignProfile.validated()`). A declined proposal's and a
    /// history line's bounds are not checked, since neither reaches a profile.
    public func validated() throws(ValidationError) -> LearnedTargets {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: LearnedTargets.currentSchemaVersion)
        var measures = Set<TendencyMeasure>()
        for (index, target) in targets.enumerated() {
            let path = "/targets/\(index)/tendency"
            if !measures.insert(target.tendency.measure).inserted {
                issues.add("\(path)/measure", "repeats measure '\(target.tendency.measure.rawValue)'")
                continue
            }
            DesignProfile.tendencyIssues(target.tendency, at: path, into: &issues)
        }
        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }

    /// The learned targets in `data`, decoded and validated. The version is read first, so a file from a later
    /// version is refused as newer even when its shape has changed.
    public static func parse(_ data: Data) throws(ValidationError) -> LearnedTargets {
        if let probe = try? ContractCoding.decoder.decode(VersionProbe.self, from: data) {
            var issues = IssueList()
            issues.checkSchemaVersion(probe.schemaVersion, current: currentSchemaVersion)
            guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        }
        let learned: LearnedTargets
        do {
            learned = try ContractCoding.decoder.decode(LearnedTargets.self, from: data)
        } catch {
            // The schema names the path of what is wrong, which the decoder's own message does not.
            let issues = JSONSchemaValidator.validate(
                data, against: jsonSchema, definitions: ContractSchemas.definitions)
            throw ValidationError(
                issues: issues.isEmpty
                    ? [ValidationIssue(path: "", problem: "does not decode: \(error.localizedDescription)")] : issues)
        }
        return try learned.validated()
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

extension LearnedTargets {
    /// These targets with `proposal` accepted on `date`: it replaces the measure's target and any declined proposal for
    /// it. A measure `profile.md` targets is stored too, and the loader's merge lets the hand-written target win
    /// (decision 1240), so the accepted one takes effect if the owner removes theirs.
    public func accepting(_ proposal: TasteProposal, at date: Date) -> LearnedTargets {
        var result = self
        result.targets.removeAll { $0.tendency.measure == proposal.measure }
        result.targets.append(
            Target(
                tendency: proposal.proposed, acceptedAt: date, liked: proposal.liked.count,
                disliked: proposal.disliked.count, roomTypes: proposal.roomTypes))
        result.declined.removeAll { $0.proposed.measure == proposal.measure }
        result.history.append(Change(action: .accepted, tendency: proposal.proposed, date: date))
        return result
    }

    /// These targets with `proposal` declined on `date`, in place of any earlier declined proposal for its measure. A
    /// target accepted earlier for the measure stays.
    public func declining(_ proposal: TasteProposal, at date: Date) -> LearnedTargets {
        var result = self
        result.declined.removeAll { $0.proposed.measure == proposal.measure }
        result.declined.append(
            Declined(proposed: proposal.proposed, sampleCount: proposal.sampleCount, declinedAt: date))
        result.history.append(Change(action: .declined, tendency: proposal.proposed, date: date))
        return result
    }

    /// These targets without the one for `measure`, removed on `date`; unchanged when there is none.
    public func removing(_ measure: TendencyMeasure, at date: Date) -> LearnedTargets {
        guard let target = target(measure) else { return self }
        var result = self
        result.targets.removeAll { $0.tendency.measure == measure }
        result.history.append(Change(action: .removed, tendency: target.tendency, date: date))
        return result
    }
}

extension DesignProfile {
    /// The ID of the personal profile made from learned targets alone.
    public static let learnedOnlyID = "learned-taste"
    /// The title of the personal profile made from learned targets alone.
    public static let learnedOnlyTitle = "Your learned taste"

    /// Whether this is the personal profile made from learned targets alone (`learnedOnly(_:)`). It says nothing about
    /// what a piece looks like, so the style vocabularies a piece or a product is judged against leave it out. The ID
    /// alone does not tell, since an override's design profile may take it. A `profile.md` written by hand under this
    /// ID reads as learned-only too and is left out with it, which is accepted: the owner can give it any other ID.
    public var isLearnedOnly: Bool {
        kind == .personal && id == Self.learnedOnlyID
    }

    /// A personal profile of `targets` alone, for an owner who has written none: it has no sources, guidance or
    /// palette, and allows no turn a room's directions do not.
    public static func learnedOnly(_ targets: [Tendency]) -> DesignProfile {
        DesignProfile(
            id: learnedOnlyID,
            title: learnedOnlyTitle,
            kind: .personal,
            summary: "Targets learned from the layouts you rated and kept.",
            version: 1,
            sources: [],
            tendencies: targets,
            allowsRugsOffDirections: false,
            allowsAngledFurniture: false,
            selection: ProfileSelection(favoredKinds: [], avoidedKinds: [], heightBias: nil),
            palette: [],
            materials: [],
            arrangement: [],
            avoid: [])
    }
}
