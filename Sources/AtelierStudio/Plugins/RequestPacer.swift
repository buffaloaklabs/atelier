import Foundation

/// Spaces a plugin's requests one every `1 / requestsPerSecond` seconds (decision 916). The first request goes at once.
/// The rate is clamped to the host's ceiling whatever the caller asks, and a rate that is not positive takes the
/// default. A wait canceled before its turn gives the turn back (decision 1016): a later caller takes the earliest turn
/// given back that is still ahead, and turns given back at the end of the line shorten it, so callers that give up do
/// not push the ones after them further out.
public actor RequestPacer {
    /// The requests a second this pacer allows, after the clamp.
    public nonisolated let requestsPerSecond: Double
    private let interval: Duration
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    private var nextAllowed: ContinuousClock.Instant?
    /// Turns taken and given back before they came, earliest first.
    private var givenBack: [ContinuousClock.Instant] = []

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
        givenBack.removeAll { $0 < current }
        let start: ContinuousClock.Instant
        if !givenBack.isEmpty {
            start = givenBack.removeFirst()
        } else {
            start = nextAllowed.map { max($0, current) } ?? current
            nextAllowed = start + interval
        }
        guard start > current else { return }
        do {
            try await sleep(start - current)
        } catch {
            giveBack(start)
            throw error
        }
    }

    /// Returns the turn at `start`; the line's end comes back over turns given back at its end.
    private func giveBack(_ start: ContinuousClock.Instant) {
        givenBack.append(start)
        givenBack.sort()
        while let end = nextAllowed, let last = givenBack.last, last + interval == end {
            givenBack.removeLast()
            nextAllowed = last
        }
    }
}
