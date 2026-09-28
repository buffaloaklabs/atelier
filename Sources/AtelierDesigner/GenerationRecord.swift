import AtelierCore
import Foundation

/// What one model call produced and cost: stored with every eval outcome.
public struct GenerationRecord: Codable, Sendable, Equatable {
    /// The registry name of the model, such as `claude-code:claude-opus-5-5`.
    public var model: String
    /// Which path produced the layout: `direct` for now, `intent` from M3.
    public var path: String
    public var startedAt: Date
    /// Seconds from sending the request to receiving the whole answer.
    public var latencySeconds: Double
    public var inputTokens: Int
    public var cachedInputTokens: Int
    public var outputTokens: Int
    public var reasoningTokens: Int
    /// The answer as the model returned it, or empty when the call failed before an answer was decoded.
    public var rawJSON: String
    /// What the conversion rejected or corrected.
    public var issues: [ValidationIssue]
    /// Why the call produced no layout, or `nil` when it did.
    public var error: String?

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
        error: String? = nil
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
        self.error = error
    }
}

/// A generator's result: the layout and its rule report when the call succeeded, and the record either way.
public struct GeneratedLayout: Sendable {
    public var layout: Layout?
    public var report: RuleReport?
    public var record: GenerationRecord
    /// The IDs, as the model wrote them, of proposed items the conversion left out.
    public var droppedItemIDs: [String]

    public init(layout: Layout?, report: RuleReport?, record: GenerationRecord, droppedItemIDs: [String] = []) {
        self.layout = layout
        self.report = report
        self.record = record
        self.droppedItemIDs = droppedItemIDs
    }
}
