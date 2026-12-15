import Foundation

/// Spaces a plugin's requests one every `1 / requestsPerSecond` seconds (decision 916). The first request goes at once.
/// The rate is clamped to the host's ceiling whatever the caller asks, and a rate that is not positive takes the
/// default.
public actor RequestPacer {
    /// The requests a second this pacer allows, after the clamp.
    public nonisolated let requestsPerSecond: Double
    private let interval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    private var nextAllowed: ContinuousClock.Instant?

    public init(
        requestsPerSecond: Double,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        let rate = requestsPerSecond > 0 ? requestsPerSecond : PluginCeilings.defaultRequestsPerSecond
        self.requestsPerSecond = min(rate, PluginCeilings.requestsPerSecond)
        self.interval = .seconds(1 / self.requestsPerSecond)
        self.now = now
        self.sleep = sleep
    }

    /// Returns when the next request may start. The slot is taken before sleeping, so requests that wait together
    /// still start one interval apart.
    public func wait() async throws {
        let current = now()
        let start = nextAllowed.map { max($0, current) } ?? current
        nextAllowed = start + interval
        if start > current { try await sleep(start - current) }
    }
}
