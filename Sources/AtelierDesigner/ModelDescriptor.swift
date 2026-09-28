import FoundationModels

/// Who pays for a model call, which decides whether the eval budget counts it.
public enum Billing: String, Codable, Sendable, CaseIterable {
    /// A Claude or ChatGPT subscription, through its CLI. Counted against `ATELIER_EVAL_CALL_CAP`.
    case subscription
    /// A metered API key.
    case api
    /// Apple's Private Cloud Compute. Counted separately and not capped.
    case privateCloudCompute
    /// Nothing, such as a scripted test model.
    case none
}

/// A model by name, with how it is billed, how many calls may run at once, and how to make it.
public struct ModelDescriptor: Sendable {
    /// The registry name, such as `claude-code:claude-opus-5-5`.
    public var name: String
    public var billing: Billing
    /// How many calls to this model may be in flight at once.
    public var concurrency: Int
    public var make: @Sendable () throws -> any LanguageModel

    public init(
        name: String,
        billing: Billing,
        concurrency: Int,
        make: @escaping @Sendable () throws -> any LanguageModel
    ) {
        self.name = name
        self.billing = billing
        self.concurrency = concurrency
        self.make = make
    }
}
