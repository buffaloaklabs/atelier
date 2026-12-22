import AtelierCore
import Foundation

/// Asks models in order until one reads an owner's request (decision 1212): the studio's chain and the CLI's are this
/// one over different models.
///
/// Any failure of a model moves to the next: a refusal, an answer that does not decode, a prompt too long for its
/// context, a model that cannot be made or reached, a timeout or a usage limit. Only the accounting's refusal, a spent
/// cap, and a canceled task stop the chain.
public enum EditParserChain {
    /// One model asked, and what came of it in words.
    public struct Attempt: Sendable, Equatable {
        public var modelName: String
        public var outcome: String
    }

    public struct Outcome: Sendable, Equatable {
        /// The request as the first model that could read it did; `nil` when none did.
        public var parsed: ParsedRequest?
        /// The model that read it.
        public var modelName: String?
        /// Every model asked, in order; one the accounting refused was not asked.
        public var attempts: [Attempt] = []
        /// Why the accounting refused a call, which stopped the chain.
        public var refusal: String?
        /// Whether the task was canceled, which stopped the chain.
        public var isCanceled = false

        /// "No model could read this request: on-device declined to answer; … has reached its usage limit."
        public var failureWords: String {
            let tried = attempts.map { "\($0.modelName) \($0.outcome)" }.joined(separator: "; ")
            return "No model could read this request" + (tried.isEmpty ? "." : ": \(tried).")
        }
    }

    /// Each call is reserved and settled through `accounting` under its own model's name. Never throws.
    public static func parse(
        _ input: EditParserInput, models: [ModelDescriptor], accounting: CallAccounting
    ) async -> Outcome {
        var outcome = Outcome()
        for descriptor in models {
            if Task.isCancelled { break }
            guard let model = try? descriptor.make() else {
                outcome.attempts.append(Attempt(modelName: descriptor.name, outcome: "is not available"))
                continue
            }
            let call = await EditParser.parse(
                input, model: model, modelName: descriptor.name, billing: descriptor.billing, accounting: accounting,
                classifyFailure: descriptor.classifyFailure)
            if Task.isCancelled { break }
            if let refusal = call.refusal {
                outcome.refusal = refusal
                return outcome
            }
            outcome.attempts.append(Attempt(modelName: descriptor.name, outcome: words(for: call)))
            if let parsed = call.parsed {
                outcome.parsed = parsed
                outcome.modelName = descriptor.name
                return outcome
            }
        }
        outcome.isCanceled = Task.isCancelled
        return outcome
    }

    /// What came of a call, read after its model's name.
    private static func words(for call: EditParseCallOutcome) -> String {
        if call.parsed != nil { return "read the request" }
        if call.refused { return "declined to answer" }
        return switch call.record.failure?.kind {
        case .limit: "has reached its usage limit"
        case .setup: "could not take this request"
        case .timeout: "took too long"
        case .transport: "did not finish"
        case .answer, nil: "gave an answer that could not be read"
        }
    }
}
