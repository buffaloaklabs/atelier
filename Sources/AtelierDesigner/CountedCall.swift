import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels

/// What one counted call produced: the answer, the call's record, and how the accounting saw it.
struct CountedCall<Answer: Sendable>: Sendable {
    /// The decoded answer, when the call succeeded and `validate` passed it.
    var answer: Answer?
    /// The call's record; its failure says why there is no answer. Empty of any failure when the call was refused.
    var record: GenerationRecord
    /// Why the accounting refused the call, so none was made; `nil` when it was made.
    var refusal: String?
    /// Whether the call was counted: it reached the model, or may have (released calls are not).
    var counted: Bool

    /// Whether the vendor's usage limit stopped the call.
    var hitUsageLimit: Bool { record.failure?.kind == .limit }
}

extension CallAccounting {
    /// One model call counted by this accounting, the one rule every loop of calls shares (the critique loop's, the
    /// judge's): reserved before it is made, which may be refused (a spent budget); then released (`nil`) when it
    /// failed before reaching the model or met the vendor's usage limit, settled failed (`false`) on a `transport` or
    /// `timeout` failure, and settled succeeded otherwise, an `answer` failure included, since the model did its work
    /// (decisions-log entries 69, 70, 72 and 153).
    ///
    /// The request is `text` followed by `images`, each attached. An answer `validate` refuses is an `answer` failure
    /// with its message. Never throws.
    func call<Answer: Generable & Sendable>(
        _ type: Answer.Type, modelName: String, model: any LanguageModel, billing: Billing,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?, path: String,
        instructions: String, text: String, images: [CGImage], validate: ((Answer) -> String?)? = nil
    ) async -> CountedCall<Answer> {
        let settle: Settle
        do {
            settle = try await begin(modelName, billing)
        } catch {
            return CountedCall(
                answer: nil,
                record: GenerationRecord(model: modelName, path: path, startedAt: Date(), latencySeconds: 0),
                refusal: "No further call was made: \(error)", counted: false)
        }
        var record = GenerationRecord(model: modelName, path: path, startedAt: Date(), latencySeconds: 0)
        let request = Prompt {
            text
            for image in images { Attachment(image) }
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        let clock = ContinuousClock()
        let start = clock.now
        var answer: Answer?
        do {
            let response = try await session.respond(
                to: request, generating: Answer.self,
                contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning))
            record.latencySeconds = durationSeconds(clock.now - start)
            record.inputTokens = response.usage.input.totalTokenCount
            record.cachedInputTokens = response.usage.input.cachedTokenCount
            record.outputTokens = response.usage.output.totalTokenCount
            record.reasoningTokens = response.usage.output.reasoningTokenCount
            record.rawJSON = response.rawContent.jsonString
            if let problem = validate?(response.content) {
                record.failure = GenerationRecord.Failure(kind: .answer, message: problem)
            } else {
                answer = response.content
            }
        } catch {
            record.latencySeconds = durationSeconds(clock.now - start)
            var (failure, raw) = DirectLayoutGenerator.failure(for: error)
            if let kind = classifyFailure?(error) { failure.kind = kind }
            record.failure = failure
            record.rawJSON = raw ?? DirectLayoutGenerator.lastResponse(in: session) ?? ""
        }
        let settlement = Self.settlement(of: record)
        await settle(settlement)
        return CountedCall(answer: answer, record: record, refusal: nil, counted: settlement != nil)
    }

    /// How a call that ended with `record` is settled, the one rule every loop of calls shares: `nil` (released) when
    /// its failure came before the model or was the vendor's usage limit, since nothing reached the model or the
    /// vendor refused it any work; `false` on `transport` or `timeout`; `true` otherwise, an `answer` failure included,
    /// since the model did its work (decisions-log entries 69, 70, 72 and 153).
    public static func settlement(of record: GenerationRecord) -> Bool? {
        guard let failure = record.failure else { return true }
        if failure.beforeModelCall || failure.kind == .limit { return nil }
        return failure.kind != .transport && failure.kind != .timeout
    }
}
