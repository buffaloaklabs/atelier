import FoundationModels

/// Who pays for a model call, which decides whether the eval budget counts it.
public enum Billing: String, Codable, Sendable, CaseIterable {
    /// A Claude or ChatGPT subscription, through its CLI. Counted against `ATELIER_EVAL_CALL_CAP`.
    case subscription
    /// A metered API key.
    case api
    /// Apple's Private Cloud Compute. Counted separately and not capped.
    case privateCloudCompute
    /// Apple's on-device model, run on this Mac. Counted separately and not capped (decision 781).
    case onDevice
    /// Nothing, such as a scripted test model.
    case none

    /// `subscription`, `API`, `Private Cloud Compute`, `on-device` or `free`, as `atelier models list` prints them.
    public var words: String {
        switch self {
        case .subscription: "subscription"
        case .api: "API"
        case .privateCloudCompute: "Private Cloud Compute"
        case .onDevice: "on-device"
        case .none: "free"
        }
    }
}

/// A model by name, with how it is billed, how many calls may run at once, and how to make it.
public struct ModelDescriptor: Sendable {
    /// The registry name, such as `claude-code:claude-opus-5-5`.
    public var name: String
    public var billing: Billing
    /// How many calls to this model may be in flight at once.
    public var concurrency: Int
    public var make: @Sendable () throws -> any LanguageModel
    /// The kind of a failure this provider's own error types report, for errors the general rules cannot place; nil
    /// leaves every error to `DirectLayoutGenerator.failure(for:)`.
    public var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?
    /// Whether the model can be asked now, read without a call; true for a model that can only tell by being asked.
    public var isAvailable: @Sendable () -> Bool

    public init(
        name: String,
        billing: Billing,
        concurrency: Int,
        make: @escaping @Sendable () throws -> any LanguageModel,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil,
        isAvailable: @escaping @Sendable () -> Bool = { true }
    ) {
        self.name = name
        self.billing = billing
        self.concurrency = concurrency
        self.make = make
        self.classifyFailure = classifyFailure
        self.isAvailable = isAvailable
    }
}
