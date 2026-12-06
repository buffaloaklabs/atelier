import Foundation

/// What the Designer and Critique sheets show of the model calls: the ledger's counts by billing, every process's calls
/// included, and this launch's count against its cap (decision 371).
public struct CallTally: Sendable, Equatable, Codable {
    /// The ledger's subscription-billed calls.
    public var subscription: Int
    /// The ledger's Private Cloud Compute calls.
    public var privateCloudCompute: Int
    /// The ledger's API-billed calls.
    public var api: Int
    /// Calls this app has made since it started.
    public var sinceLaunch: Int
    /// The most calls one launch may make.
    public var launchCap: Int

    /// How many more calls this launch may make.
    public var remaining: Int { max(0, launchCap - sinceLaunch) }

    public init(subscription: Int, privateCloudCompute: Int, api: Int, sinceLaunch: Int, launchCap: Int) {
        self.subscription = subscription
        self.privateCloudCompute = privateCloudCompute
        self.api = api
        self.sinceLaunch = sinceLaunch
        self.launchCap = launchCap
    }
}

/// A model the studio offers, by its registry name, with its billing in words and how many calls to it may run at once.
public struct ModelChoice: Sendable, Equatable, Identifiable, Codable {
    public var id: String { name }
    /// The registry name, such as `claude-code:claude-opus-5-5`.
    public var name: String
    /// How it is billed, in the words `atelier models list` prints, such as "subscription".
    public var billing: String
    public var concurrency: Int

    public init(name: String, billing: String, concurrency: Int) {
        self.name = name
        self.billing = billing
        self.concurrency = concurrency
    }
}

/// Why the tally cannot be read: the ledger's own words.
public struct CallTallyError: Error, Sendable, Equatable, CustomStringConvertible {
    public var description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// The ledger and the launch's count as the sheets read them. The app passes the real one (`AtelierStudioModels`);
/// tests and screenshots pass a stand-in.
public protocol CallLedgerReading: Sendable {
    /// The models the studio offers, in `ModelRegistry.knownNames` order.
    var modelChoices: [ModelChoice] { get }
    /// The tally now; throws the ledger's own words when it cannot be read.
    func tally() async throws(CallTallyError) -> CallTally
}
