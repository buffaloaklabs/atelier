import Foundation
import Synchronization

/// One pacer per plugin for whatever fetches from the plugin's hosts at the same time (decision 1790): the app makes
/// one of these with its plugin services and hands it to the Catalogs pane's runs and to Suggest…'s photos, so
/// together they keep to the rate the plugin declares. It is a value that is passed in, never a global: whoever is
/// handed none paces alone, as a command or a test does.
///
/// An update can change a plugin's rate. The next caller then gets a new pacer at the new rate, and one that already
/// holds the old pacer keeps it until it asks again, which for photos is the next sheet.
public final class PluginPacers: Sendable {
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    private let pacers = Mutex<[String: RequestPacer]>([:])

    /// `now` and `sleep` are every pacer's clock, which tests replace.
    public init(
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.sleep = sleep
    }

    /// Plugin `id`'s pacer: the same one each time, until its rate changes.
    public func pacer(for id: String, requestsPerSecond: Double) -> RequestPacer {
        pacers.withLock { pacers in
            let made = RequestPacer(requestsPerSecond: requestsPerSecond, now: now, sleep: sleep)
            // Compared after the clamp, so a rate over the ceiling is not a new rate each time.
            if let known = pacers[id], known.requestsPerSecond == made.requestsPerSecond { return known }
            pacers[id] = made
            return made
        }
    }
}
