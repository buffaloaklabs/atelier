import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import Synchronization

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

/// What the judge is shown of one product: its own photo and text, nothing of the owner's (spec section 5.3).
public struct JudgeProduct: Sendable {
    public var itemID: String
    public var name: String
    public var brand: String
    public var bulletText: String
    public var photo: CGImage?

    public init(itemID: String, name: String, brand: String, bulletText: String, photo: CGImage?) {
        self.itemID = itemID
        self.name = name
        self.brand = brand
        self.bulletText = bulletText
        self.photo = photo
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

    /// The kind of a model call's error, by the framework's error types case by case.
    public static func of(_ error: any Error) -> JudgeErrorKind {
        switch error {
        case is GeneratedContent.ParsingError, is StyleJudgeProblem:
            return .answer
        case let current as LanguageModelError:
            switch current {
            case .rateLimited: return .rateLimited
            case .timeout: return .network
            case .refusal, .guardrailViolation: return .answer
            case .contextSizeExceeded, .unsupportedCapability, .unsupportedTranscriptContent,
                .unsupportedGenerationGuide,
                .unsupportedLanguageOrLocale:
                return .setup
            @unknown default: return .other
            }
        case let privateCloud as PrivateCloudComputeLanguageModel.Error:
            switch privateCloud {
            case .quotaLimitReached: return .quotaLimitReached
            case .serviceUnavailable: return .serviceUnavailable
            case .networkFailure: return .network
            @unknown default: return .other
            }
        case let session as LanguageModelSession.Error:
            switch session {
            case .concurrentRequests: return .concurrentRequests
            case .transcriptMutationWhileResponding: return .setup
            @unknown default: return .other
            }
        case is SystemLanguageModel.Error:
            return .setup
        default:
            return deprecatedKind(of: error) ?? .other
        }
    }

    /// The kind of the deprecated `LanguageModelSession.GenerationError`, which older executors still throw.
    @diagnose(DeprecatedDeclaration, as: ignored)
    private static func deprecatedKind(of error: any Error) -> JudgeErrorKind? {
        guard let error = error as? LanguageModelSession.GenerationError else { return nil }
        switch error {
        case .rateLimited: return .rateLimited
        case .concurrentRequests: return .concurrentRequests
        case .decodingFailure, .refusal, .guardrailViolation: return .answer
        case .exceededContextWindowSize, .unsupportedGuide, .unsupportedLanguageOrLocale, .assetsUnavailable:
            return .setup
        @unknown default: return .other
        }
    }
}

/// One judgment's result: the judgment, the call's record, and the failure's kind.
public struct StyleJudgeOutcome: Sendable {
    public var judgment: StyleJudgment?
    public var record: GenerationRecord
    public var errorKind: JudgeErrorKind?
}

/// Judges one product's style against the profiles (decision 784): one call, its photo attached when asked, answering
/// `StyleJudgmentWire`. Uncounted here: a judging pass counts its calls as one ledger entry (decision 781).
public enum StyleJudge {
    public static let path = "style-judge"

    /// Never throws: a failure is in the outcome's record and `errorKind`. `promptVersion` picks the instructions.
    public static func judge(
        _ product: JudgeProduct, profiles: [DesignProfile], withPhoto: Bool, model: any LanguageModel,
        modelName: String, billing: Billing, promptVersion: Int = StyleJudgePrompt.version
    ) async -> StyleJudgeOutcome {
        let words = StyleJudgment.materialWords(profiles: profiles)
        let ids = profiles.map(\.id)
        let images = withPhoto ? product.photo.map { [$0] } ?? [] : []
        let caught = Mutex<JudgeErrorKind?>(nil)
        let call = await CallAccounting.uncounted.call(
            StyleJudgmentWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: { error in
                caught.withLock { $0 = JudgeErrorKind.of(error) }
                return nil
            },
            path: path, instructions: StyleJudgePrompt.instructions(version: promptVersion),
            text: StyleJudgePrompt.request(product: product, profiles: profiles, withPhoto: !images.isEmpty),
            images: images,
            validate: { wire in
                if case .failure(let problem) = wire.converted(profiles: ids, materialWords: words) {
                    return problem.description
                }
                return nil
            })
        guard let wire = call.answer else {
            let kind: JudgeErrorKind? =
                call.record.failure.map { failure in
                    if failure.kind == .answer { return .answer }
                    return caught.withLock { $0 } ?? .other
                }
            return StyleJudgeOutcome(judgment: nil, record: call.record, errorKind: kind ?? .other)
        }
        switch wire.converted(profiles: ids, materialWords: words) {
        case .success(let judgment): return StyleJudgeOutcome(judgment: judgment, record: call.record, errorKind: nil)
        case .failure: return StyleJudgeOutcome(judgment: nil, record: call.record, errorKind: .answer)
        }
    }
}
