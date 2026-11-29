import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import ImageIO

/// One call to a blind judge (`JudgePrompt`): the case's layouts, their plans attached when the model can see them,
/// answered as a `JudgeAnswer` that must be a permutation.
///
/// The call is counted by the same rule as the critique loop's (`CallAccounting.call`): reserved before it is made,
/// which may be refused; released when it failed before reaching the model or met the vendor's usage limit; settled
/// failed on a `transport` or `timeout` failure; settled succeeded otherwise, an `answer` failure included. An answer
/// that is not a permutation is an `answer` failure.
public struct JudgeCall: Sendable {
    /// What one call produced.
    public struct Result: Sendable {
        /// The answer, when it decoded and is a permutation.
        public var answer: JudgeAnswer?
        /// The call's record; its failure says why there is no answer.
        public var record: GenerationRecord
        /// Why `accounting` refused the call, so none was made; then `record` has no failure and `answer` is `nil`.
        public var refused: String?
        /// The prompt's text as sent, with the image note when plans were attached.
        public var sentPrompt: String
        /// How many plans were attached: every layout's, or 0.
        public var plansAttached: Int
    }

    /// The path a judge call's record is on.
    public static let path = "judge"

    public var modelName: String
    public var model: any LanguageModel
    public var billing: Billing
    /// The provider's own failure classifier, consulted before the general rules.
    public var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?
    public var accounting: CallAccounting

    public init(
        modelName: String, model: any LanguageModel, billing: Billing,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil,
        accounting: CallAccounting = .uncounted
    ) {
        self.modelName = modelName
        self.model = model
        self.billing = billing
        self.classifyFailure = classifyFailure
        self.accounting = accounting
    }

    /// A call to the model `descriptor` makes, named, billed and classified by the descriptor. Throws what making the
    /// model throws.
    public init(descriptor: ModelDescriptor, accounting: CallAccounting = .uncounted) throws {
        self.init(
            modelName: descriptor.name, model: try descriptor.make(), billing: descriptor.billing,
            classifyFailure: descriptor.classifyFailure, accounting: accounting)
    }

    /// Asks the judge to assign `letters` (the layouts, in the order shown) to `labels` (the directions' IDs), with
    /// `plans` the layouts' PNGs in the same order, attached when every one is given and the model can see. Never
    /// throws: a failure is in the result's record.
    public func ask(
        _ prompt: (instructions: String, prompt: String), letters: [String], labels: [String], plans: [Data]
    ) async -> Result {
        // Every plan or none: a judge shown some layouts' plans and not others' would read the gap.
        let images = model.capabilities.contains(.vision) ? plans.compactMap(Self.image) : []
        let attached = !letters.isEmpty && images.count == letters.count ? images : []
        let text =
            attached.isEmpty ? prompt.prompt : prompt.prompt + "\n\n" + JudgePrompt.imageNote(letters: letters)
        let call = await accounting.call(
            JudgeAnswer.self, modelName: modelName, model: model, billing: billing, classifyFailure: classifyFailure,
            path: Self.path, instructions: prompt.instructions, text: text, images: attached,
            validate: { $0.problem(letters: letters, labels: labels) })
        return Result(
            answer: call.answer, record: call.record, refused: call.refusal, sentPrompt: text,
            plansAttached: call.refusal == nil ? attached.count : 0)
    }

    private static func image(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
