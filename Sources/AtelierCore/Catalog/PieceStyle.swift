import Foundation

/// A piece's style reading (decision 1060): the owner's own choice, the style judge's reading, or both, the choice
/// winning. Stored in the piece, in `<house>/pieces/catalog.json`, so a reading made on one Mac is the house's on every
/// Mac. Nothing that measures reads it: no rule, score, solver or plan.
public struct PieceStyle: Codable, Sendable, Equatable {
    /// Where the reading in force came from.
    public enum Origin: String, Codable, Sendable, CaseIterable {
        /// The owner chose it in the piece sheet.
        case owner
        /// The judge read the piece's main photo.
        case photo
        /// The judge read a picture of the piece's 3D model.
        case modelRender
    }

    /// The owner's choice: complete, so a profile they mark neither typical nor compatible reads `off`.
    public struct Choice: Codable, Sendable, Equatable {
        /// Profile IDs the piece is typical of; at least one.
        public var typical: [String]
        /// Profile IDs it is compatible with; none also typical.
        public var compatible: [String]
        public var date: Date

        public init(typical: [String], compatible: [String] = [], date: Date) {
            self.typical = typical
            self.compatible = compatible
            self.date = date
        }
    }

    /// The style judge's reading of one image (decision 1062).
    public struct Judged: Codable, Sendable, Equatable {
        /// `photo` or `modelRender`, never `owner`.
        public var origin: Origin
        public var judgment: StyleJudgment
        /// The judge's model, by registry name.
        public var model: String
        public var promptVersion: Int
        /// Each profile's `version` when it was judged, by ID.
        public var profileVersions: [String: Int]
        /// The SHA-256, as 64 lowercase hex characters, of the photo's bytes, or of the model file's for a render: a
        /// Mac judges again only when its own source has another digest (decision 1062).
        public var sourceSHA256: String
        public var date: Date

        public init(
            origin: Origin, judgment: StyleJudgment, model: String, promptVersion: Int,
            profileVersions: [String: Int] = [:], sourceSHA256: String, date: Date
        ) {
            self.origin = origin
            self.judgment = judgment
            self.model = model
            self.promptVersion = promptVersion
            self.profileVersions = profileVersions
            self.sourceSHA256 = sourceSHA256
            self.date = date
        }
    }

    public var choice: Choice?
    public var judged: Judged?

    public init(choice: Choice? = nil, judged: Judged? = nil) {
        self.choice = choice
        self.judged = judged
    }

    /// The reading in force's origin: `owner` with a choice, else the judge's; `nil` with neither.
    public var origin: Origin? {
        choice != nil ? .owner : judged?.origin
    }

    /// The verdict for `profileID` under the reading in force. The owner's choice is complete: a profile it does not
    /// mark is `off`. A judge's reading that does not name the profile (judged before it shipped) gives `nil`, which
    /// leaves the piece out of that profile's average rather than counting it `off`.
    public func verdict(for profileID: String) -> StyleVerdict? {
        if let choice {
            if choice.typical.contains(profileID) { return .typical }
            if choice.compatible.contains(profileID) { return .compatible }
            return .off
        }
        return judged?.judgment.verdicts[profileID]
    }

    /// The profiles of `ids`, in their order, the reading in force calls typical.
    public func typicalProfiles(in ids: [String]) -> [String] {
        ids.filter { verdict(for: $0) == .typical }
    }

    /// The profiles of `ids`, in their order, the reading in force calls compatible.
    public func compatibleProfiles(in ids: [String]) -> [String] {
        ids.filter { verdict(for: $0) == .compatible }
    }

    /// Whether `text` is a SHA-256 digest as 64 lowercase hexadecimal characters.
    public static func isDigest(_ text: String) -> Bool {
        text.utf8.count == 64 && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Adds an issue under `path` for each problem: neither part, a choice with no typical profile or a profile
    /// marked twice, a profile ID that is not one, a judged origin of `owner`, a prompt version below 1, an empty model,
    /// a digest that is not 64 lowercase hex characters, and a judgment with no verdicts.
    func check(at path: String, into issues: inout IssueList) {
        if choice == nil, judged == nil { issues.add(path, "has neither the owner's choice nor a judged reading") }
        if let choice {
            if choice.typical.isEmpty { issues.add("\(path)/choice/typical", "is empty; mark at least one profile") }
            for (key, ids) in [("typical", choice.typical), ("compatible", choice.compatible)] {
                var seen: Set<String> = []
                for (index, id) in ids.enumerated() {
                    if !DesignProfile.isValidID(id) {
                        issues.add("\(path)/choice/\(key)/\(index)", "is '\(id)', not a profile ID")
                    } else if !seen.insert(id).inserted {
                        issues.add("\(path)/choice/\(key)/\(index)", "is '\(id)', which is listed earlier")
                    }
                }
            }
            for id in Set(choice.typical).intersection(choice.compatible).sorted() {
                issues.add("\(path)/choice/compatible", "lists '\(id)', which is marked typical too")
            }
        }
        if let judged {
            if judged.origin == .owner {
                issues.add("\(path)/judged/origin", "is owner; a judged reading is a photo's or a model render's")
            }
            if judged.promptVersion < 1 {
                issues.add("\(path)/judged/promptVersion", "is \(judged.promptVersion), not 1 or more")
            }
            if judged.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.add("\(path)/judged/model", "is empty")
            }
            if !PieceStyle.isDigest(judged.sourceSHA256) {
                issues.add("\(path)/judged/sourceSHA256", "is not 64 lowercase hexadecimal characters")
            }
            if judged.judgment.verdicts.isEmpty {
                issues.add("\(path)/judged/judgment/verdicts", "is empty")
            }
            for id in judged.judgment.verdicts.keys.sorted() where !DesignProfile.isValidID(id) {
                issues.add("\(path)/judged/judgment/verdicts", "names '\(id)', not a profile ID")
            }
        }
    }
}
