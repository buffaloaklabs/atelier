import AtelierCore
import Foundation

/// What one model call produced and cost: stored with every eval outcome.
public struct GenerationRecord: Codable, Sendable, Equatable {
    /// The registry name of the model, such as `claude-code:claude-opus-5-5`.
    public var model: String
    /// Which path produced the layout: `direct` (a model places every item), `direct-repaired` (a recorded direct
    /// layout repaired by `LayoutRepairer`), `intent` (a model states an intent and the solver places it) or
    /// `solver-hand-intent` (the solver places a hand-written intent, with no model call); for the critique loop,
    /// `critique-review` (one review of one candidate) or `critique-choice` (the choice among them).
    public var path: String
    public var startedAt: Date
    /// Seconds from sending the request to receiving the whole answer.
    public var latencySeconds: Double
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int
    /// The answer as the model returned it, even when it does not decode; empty when no answer arrived.
    public var rawJSON: String
    /// What the conversion rejected or corrected, with JSON Pointers into the answer; on the intent path, also what the
    /// solver reported: an unplaced item's reason at `/items/<item ID>` and a note at `/solver`.
    public var issues: [ValidationIssue]
    /// Why the call produced no layout, or `nil` when it did.
    public var failure: Failure?
    /// Seconds the solver took to place the intent, apart from the model's `latencySeconds`; `nil` when no solver ran,
    /// as on the direct path or when the intent did not convert. Decoded as `nil` when absent.
    public var solverSeconds: Double?

    public init(
        model: String,
        path: String,
        startedAt: Date,
        latencySeconds: Double,
        inputTokens: Int = 0,
        cachedInputTokens: Int = 0,
        outputTokens: Int = 0,
        reasoningTokens: Int = 0,
        rawJSON: String = "",
        issues: [ValidationIssue] = [],
        failure: Failure? = nil,
        solverSeconds: Double? = nil
    ) {
        self.model = model
        self.path = path
        self.startedAt = startedAt
        self.latencySeconds = latencySeconds
        self.inputTokens = inputTokens
        self.cachedInputTokens = cachedInputTokens
        self.outputTokens = outputTokens
        self.reasoningTokens = reasoningTokens
        self.rawJSON = rawJSON
        self.issues = issues
        self.failure = failure
        self.solverSeconds = solverSeconds
    }
}

extension GenerationRecord {
    /// Why a call produced no layout.
    public struct Failure: Codable, Sendable, Equatable {
        public enum Kind: String, Codable, Sendable {
            /// The model's result: its output is not JSON or does not decode, makes a layout that fails validation or
            /// that places no items of its own, or is a refusal or guardrail violation. Never retried; counts against
            /// the model.
            case answer
            /// The harness or the request is at fault and the failure will recur: the context is too small, a guide,
            /// language or capability is unsupported, the model cannot be made, the room cannot be loaded, or the CLI
            /// cannot be launched. Never retried; does not count against the model.
            case setup
            /// The call did not complete and may on a retry: a non-zero exit, a service's own timeout, cancellation, a
            /// rate or quota limit, the network, the service, concurrent requests, missing assets, or a truncated CLI
            /// stream. Retried once per case and model in a run.
            case transport
            /// The call ran to the harness's time limit (`SystemSubprocess.timeout`) with the model still working: the
            /// model's result, like `answer`. Counts against the model, is counted in the ledger as a failed call, and
            /// is never retried.
            case timeout
            /// The vendor's usage limit for the account is reached: the call did no model work, and every further call
            /// to the model fails until the limit resets. Not the model's result; its reservation is released, the run
            /// makes no further calls to that model, and a resume runs the case again without counting a retry.
            case limit
        }

        public var kind: Kind
        public var message: String
        /// Whether the failure is known to have come before any request reached the model, such as a CLI that could
        /// not be launched. Such a call is released from the budget, not counted.
        public var beforeModelCall: Bool

        public init(kind: Kind, message: String, beforeModelCall: Bool = false) {
            self.kind = kind
            self.message = message
            self.beforeModelCall = beforeModelCall
        }

        private enum CodingKeys: String, CodingKey {
            case kind
            case message
            case beforeModelCall
        }

        /// A failure recorded before `beforeModelCall` existed reads as one that may have reached the model.
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                kind: try container.decode(Kind.self, forKey: .kind),
                message: try container.decode(String.self, forKey: .message),
                beforeModelCall: try container.decodeIfPresent(Bool.self, forKey: .beforeModelCall) ?? false)
        }
    }
}

/// An error that says whether the model answered badly or the call itself failed, and carries the raw answer when
/// there is one. The CLI-backed models' errors conform; any other error counts as a transport failure.
public protocol GenerationFailureClassifying: Error {
    var failureKind: GenerationRecord.Failure.Kind { get }
    /// The model's answer as it arrived, when the error carries one.
    var rawAnswer: String? { get }
    /// Whether the error is known to come before any request reached the model.
    var precedesModelCall: Bool { get }
}

extension GenerationFailureClassifying {
    public var precedesModelCall: Bool { false }
}

/// A generator's result: the layout and its rule report when the call succeeded, and the record either way.
public struct GeneratedLayout: Sendable {
    public var layout: Layout?
    public var report: RuleReport?
    public var record: GenerationRecord
    /// The IDs, as the model wrote them, of proposed items the conversion left out.
    public var droppedItemIDs: [String]
    /// On the intent path, the indices of the proposal's relations the conversion left out; `nil` on the direct path,
    /// which has no relations.
    public var droppedRelations: [Int]?
    /// On the intent path, the optional items of the intent the solver left out of the layout so the rest would fit;
    /// `nil` on the direct path or when no solver ran.
    public var solverDroppedItemIDs: [String]?

    public init(
        layout: Layout?,
        report: RuleReport?,
        record: GenerationRecord,
        droppedItemIDs: [String] = [],
        droppedRelations: [Int]? = nil,
        solverDroppedItemIDs: [String]? = nil
    ) {
        self.layout = layout
        self.report = report
        self.record = record
        self.droppedItemIDs = droppedItemIDs
        self.droppedRelations = droppedRelations
        self.solverDroppedItemIDs = solverDroppedItemIDs
    }
}
