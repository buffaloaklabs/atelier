import AtelierCore
import Foundation
import FoundationModels
import Synchronization

/// One parse's result: the request read, the call's record, and how the call ended.
public struct EditParseCallOutcome: Sendable {
    /// The request read through `EditRequestConversion`, when the model answered in the wire's shape.
    public var parsed: ParsedRequest?
    /// Whether `parsed` is only a question Core fell back to, having read nothing in the answer
    /// (`EditRequestConversion.Reading.isFallbackQuestion`).
    public var isFallbackQuestion: Bool
    public var record: GenerationRecord
    /// Why the accounting refused the call, so none was made.
    public var refusal: String?
    /// Whether the model declined to answer, a refusal or a guardrail violation (`JudgeErrorKind.isRefusal`).
    public var refused: Bool
    /// Whether the vendor's usage limit stopped the call (decision 1180).
    public var hitUsageLimit: Bool
    /// Whether the accounting counted the call.
    public var counted: Bool

    public init(
        parsed: ParsedRequest?, isFallbackQuestion: Bool = false, record: GenerationRecord, refusal: String? = nil,
        refused: Bool = false, hitUsageLimit: Bool = false, counted: Bool = false
    ) {
        self.parsed = parsed
        self.isFallbackQuestion = isFallbackQuestion
        self.record = record
        self.refusal = refusal
        self.refused = refused
        self.hitUsageLimit = hitUsageLimit
        self.counted = counted
    }
}

/// Reads an owner's request into edits with one counted model call (decision 1204), answering `EditRequestWire` and
/// read by `EditRequestConversion` (decision 1203). No image is attached: the prompt names every item.
public enum EditParser {
    public static let path = "edit-parser"

    /// One call through `accounting`, never throwing; no image is attached. An answer the conversion cannot read at
    /// all is an `answer` failure.
    public static func parse(
        _ input: EditParserInput, model: any LanguageModel, modelName: String, billing: Billing,
        accounting: CallAccounting, classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
    ) async -> EditParseCallOutcome {
        let refused = Mutex(false)
        let call = await accounting.call(
            EditRequestWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: { error in
                refused.withLock { $0 = JudgeErrorKind.isRefusal(error) }
                // The descriptor's reading of a CLI's errors, such as its usage limit, which the accounting releases.
                return classifyFailure?(error)
            },
            path: path, instructions: EditParserPrompt.instructions, text: EditParserPrompt.request(input),
            images: [])
        if let refusal = call.refusal {
            return EditParseCallOutcome(parsed: nil, record: call.record, refusal: refusal)
        }
        guard let wire = call.answer else {
            return EditParseCallOutcome(
                parsed: nil, record: call.record, refused: refused.withLock { $0 },
                hitUsageLimit: call.hitUsageLimit, counted: call.counted)
        }
        let titles = Dictionary(input.profiles.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let reading = EditRequestConversion.read(
            wire, words: input.words, history: input.history, layout: input.layout, room: input.room,
            profileTitles: titles, pieceIDs: input.housePieces.map(\.id))
        return EditParseCallOutcome(
            parsed: reading.parsed, isFallbackQuestion: reading.isFallbackQuestion, record: call.record,
            counted: call.counted)
    }
}
