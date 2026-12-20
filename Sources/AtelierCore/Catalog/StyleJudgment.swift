import Foundation

// The plain types of a style judgment (decision 784), kept in Core so the suggestion index stores them without
// importing the designer (decision 868).

/// How a product suits one style.
public enum StyleVerdict: String, Codable, Sendable, CaseIterable {
    /// A designer would choose it for the style.
    case typical
    /// It would sit well in the style.
    case compatible
    case off
}

public enum VisualWeight: String, Codable, Sendable, CaseIterable {
    case light, medium, heavy
}

public enum Legs: String, Codable, Sendable, CaseIterable {
    case exposed, plinthOrSkirted, none
}

public enum Ornament: String, Codable, Sendable, CaseIterable {
    case none, some, much
}

/// A product judged in Drawing Room's words (decision 784): a verdict per profile, the kind it looks like, and its
/// attributes from closed lists. No number and no sentence a model wrote.
public struct StyleJudgment: Codable, Sendable, Equatable {
    /// The kind word for "not furniture".
    public static let notFurnitureWord = "notFurniture"

    /// Per profile ID, the verdict.
    public var verdicts: [String: StyleVerdict]
    /// The kind the judge proposed; nil when it said not furniture.
    public var kind: FurnitureKind?
    public var notFurniture: Bool
    /// The materials, each one of `materialWords(profiles:)`.
    public var materials: [String]
    public var visualWeight: VisualWeight
    public var legs: Legs
    public var ornament: Ornament
    /// How many materials the answer gave outside the list, dropped.
    public var droppedMaterials: Int

    public init(
        verdicts: [String: StyleVerdict], kind: FurnitureKind?, notFurniture: Bool, materials: [String],
        visualWeight: VisualWeight, legs: Legs, ornament: Ornament, droppedMaterials: Int
    ) {
        self.verdicts = verdicts
        self.kind = kind
        self.notFurniture = notFurniture
        self.materials = materials
        self.visualWeight = visualWeight
        self.legs = legs
        self.ornament = ornament
        self.droppedMaterials = droppedMaterials
    }

    /// The general material words every judgment may use besides the profiles' own.
    public static let generalMaterials = [
        "wood light", "wood dark", "metal", "glass", "stone", "leather", "upholstered", "rattan or cane", "plastic",
        "lacquer",
    ]

    /// The closed material list: the profiles' `materials` words, then the general ones, lowercased, each once.
    public static func materialWords(profiles: [DesignProfile]) -> [String] {
        var words: [String] = []
        for word in profiles.flatMap(\.materials) + generalMaterials {
            let folded = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !folded.isEmpty, !words.contains(folded) { words.append(folded) }
        }
        return words
    }
}

/// A failed judgment's kind, finer than `GenerationRecord.Failure.Kind`: the throttles are told apart from network
/// drops, since a judging pass backs off on the first and retries the second later (decision 784).
public enum JudgeErrorKind: String, Codable, Sendable, CaseIterable {
    case rateLimited, quotaLimitReached, serviceUnavailable, concurrentRequests, network, answer, setup, other

    /// Whether a pass should wait before its next call.
    public var isThrottle: Bool {
        switch self {
        case .rateLimited, .quotaLimitReached, .serviceUnavailable, .concurrentRequests: true
        default: false
        }
    }

    /// Whether the model's usage limit for the account is spent, Private Cloud Compute's daily quota or a CLI's usage
    /// limit, so further calls to it fail until the limit resets: the suggestion index moves on to the next model in its
    /// chain (decision 1180). Still a throttle, which a model with none after it backs off from.
    public var isUsageLimit: Bool { self == .quotaLimitReached }
}
