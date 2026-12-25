import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import Synchronization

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

extension JudgeErrorKind {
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

    /// Whether a model call's error is the model declining to answer: a refusal or a guardrail violation, in the
    /// current error type or the deprecated one. An answer that fails validation, a transport, throttle or setup failure
    /// is not one (decision 1120).
    public static func isRefusal(_ error: any Error) -> Bool {
        if let current = error as? LanguageModelError {
            switch current {
            case .refusal, .guardrailViolation: return true
            default: return false
            }
        }
        return deprecatedIsRefusal(error)
    }

    @diagnose(DeprecatedDeclaration, as: ignored)
    private static func deprecatedIsRefusal(_ error: any Error) -> Bool {
        guard let error = error as? LanguageModelSession.GenerationError else { return false }
        switch error {
        case .refusal, .guardrailViolation: return true
        default: return false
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
    /// The failure's message when the call failed (decision 1110).
    public var errorMessage: String?
    /// Why the accounting refused the call, so none was made (decision 1063).
    public var refusal: String?
    /// Whether the accounting counted the call.
    public var counted: Bool = false
    /// Whether the model declined to answer, a refusal or a guardrail violation (`JudgeErrorKind.isRefusal`): the
    /// suggestion index asks the next judge in its chain about that product alone (decision 1180).
    public var refused: Bool = false
}

/// Judges one product's style against the profiles (decision 784): one call, its photo attached when asked, answering
/// `StyleJudgmentWire`. Counted by `accounting`: uncounted by default, as a judging pass counts its calls as one ledger
/// entry (decision 781); the studio and `atelier pieces judge-styles` count each call (decisions 1063 and 1064).
public enum StyleJudge {
    public static let path = "style-judge"

    /// Never throws: a failure is in the outcome's record and `errorKind`. `promptVersion` picks the instructions.
    public static func judge(
        _ product: JudgeProduct, profiles: [DesignProfile], withPhoto: Bool, model: any LanguageModel,
        modelName: String, billing: Billing, promptVersion: Int = StyleJudgePrompt.version,
        accounting: CallAccounting = .uncounted,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
    ) async -> StyleJudgeOutcome {
        let words = StyleJudgment.materialWords(profiles: profiles)
        let ids = profiles.map(\.id)
        let personal = Set(profiles.filter { $0.kind == .personal }.map(\.id))
        let images = withPhoto ? product.photo.map { [$0] } ?? [] : []
        // A model that cannot see is never sent an image (decision 1073): refused before any call.
        if !images.isEmpty, !model.capabilities.contains(.vision) {
            return StyleJudgeOutcome(
                judgment: nil,
                record: GenerationRecord(model: modelName, path: path, startedAt: Date(), latencySeconds: 0),
                errorKind: .setup, refusal: "\(modelName) cannot read images, so it cannot judge a style from one.",
                counted: false)
        }
        let caught = Mutex<JudgeErrorKind?>(nil)
        let refused = Mutex(false)
        let call = await accounting.call(
            StyleJudgmentWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: { error in
                caught.withLock { $0 = JudgeErrorKind.of(error) }
                refused.withLock { $0 = JudgeErrorKind.isRefusal(error) }
                // The descriptor's reading of a CLI's errors, such as its usage limit, which the accounting releases.
                return classifyFailure?(error)
            },
            path: path, instructions: StyleJudgePrompt.instructions(version: promptVersion),
            text: StyleJudgePrompt.request(product: product, profiles: profiles, withPhoto: !images.isEmpty),
            images: images,
            validate: { wire in
                if case .failure(let problem) = wire.converted(profiles: ids, optional: personal, materialWords: words)
                {
                    return problem.description
                }
                return nil
            })
        if let refusal = call.refusal {
            return StyleJudgeOutcome(
                judgment: nil, record: call.record, errorKind: .setup, refusal: refusal, counted: false)
        }
        guard let wire = call.answer else {
            let kind: JudgeErrorKind? =
                call.record.failure.map { failure in
                    if failure.kind == .answer { return .answer }
                    // A CLI's usage limit (`CLIModelError`'s `limit`) reads as Private Cloud Compute's quota does, so
                    // the suggestion index moves on to the next judge in its chain (decision 1180).
                    if call.hitUsageLimit { return .quotaLimitReached }
                    return caught.withLock { $0 } ?? .other
                }
            return StyleJudgeOutcome(
                judgment: nil, record: call.record, errorKind: kind ?? .other,
                errorMessage: call.record.failure?.message, counted: call.counted,
                refused: refused.withLock { $0 })
        }
        switch wire.converted(profiles: ids, optional: personal, materialWords: words) {
        case .success(let judgment):
            return StyleJudgeOutcome(judgment: judgment, record: call.record, errorKind: nil, counted: call.counted)
        case .failure(let problem):
            return StyleJudgeOutcome(
                judgment: nil, record: call.record, errorKind: .answer, errorMessage: problem.description,
                counted: call.counted)
        }
    }
}
