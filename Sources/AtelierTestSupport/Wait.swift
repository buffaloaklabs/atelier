import Foundation
import Synchronization

/// A wait that ran out of time: what it waited for and how long.
public struct WaitTimedOut: Error, Equatable, CustomStringConvertible {
    public var what: String
    public var limit: Duration

    public var description: String { "Waited \(limit) for \(what), and it did not happen." }
}

/// Waits with a limit, so a test whose event never comes fails and says what it waited for, rather than holding CI
/// until the job is killed (decision 2053). A canceled test ends its wait.
public enum Wait {
    /// Long enough for a loaded CI runner; a wait that succeeds ends as soon as its event comes.
    public static let limit: Duration = .seconds(60)

    /// How many times a wait looks again after only a yield, before it sleeps between looks.
    private static let quickLooks = 1_000

    /// Returns once `holds` is true, looked at on the caller's actor; throws `WaitTimedOut`, naming `what`, after
    /// `limit`.
    public static func until(
        _ what: String, within limit: Duration = limit, isolation: isolated (any Actor)? = #isolation,
        _ holds: () throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + limit
        var looks = 0
        while try !holds() {
            try Task.checkCancellation()
            if ContinuousClock.now >= deadline {
                // The event may have come while this task waited for its turn.
                if try holds() { return }
                throw WaitTimedOut(what: what, limit: limit)
            }
            looks += 1
            if looks < quickLooks {
                await Task.yield()
            } else {
                try await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    /// The value of `task`, or its error; throws `WaitTimedOut`, naming `what`, when it has not ended within `limit`.
    /// For a task a test has just canceled, whose plain `value` would wait forever if the cancel did nothing.
    public static func value<Success: Sendable, Failure: Error>(
        of task: Task<Success, Failure>, _ what: String, within limit: Duration = limit,
        isolation: isolated (any Actor)? = #isolation
    ) async throws -> Success {
        let ended = Ended<Success, Failure>()
        Task {
            let result = await task.result
            ended.result.withLock { $0 = result }
        }
        try await until(what, within: limit) { ended.result.withLock { $0 != nil } }
        guard let result = ended.result.withLock({ $0 }) else { throw WaitTimedOut(what: what, limit: limit) }
        return try result.get()
    }

    private final class Ended<Success: Sendable, Failure: Error>: Sendable {
        let result = Mutex<Result<Success, Failure>?>(nil)
    }
}
