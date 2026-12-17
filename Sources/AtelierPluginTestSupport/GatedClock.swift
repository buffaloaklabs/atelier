import Foundation
import Synchronization

/// A clock for pacer tests that does not read the wall (decision 1016). Its time moves only when a sleep returns, by
/// the sleep's length. While it is shut, every sleep waits until the clock opens or its task is canceled, which throws
/// `CancellationError`, as a real sleep does. Every sleep's length is recorded, so a test reads how long each caller
/// would have waited without waiting.
public final class GatedClock: Sendable {
    private struct State {
        var open: Bool
        var elapsed: Duration = .zero
        var sleeps: [Duration] = []
        var waiting: [UUID: (duration: Duration, continuation: CheckedContinuation<Void, any Error>)] = [:]
    }

    private let state: Mutex<State>
    public let start = ContinuousClock.now

    public init(open: Bool = true) {
        state = Mutex(State(open: open))
    }

    public var now: ContinuousClock.Instant { start + state.withLock { $0.elapsed } }
    /// Every sleep asked for, in order.
    public var sleeps: [Duration] { state.withLock { $0.sleeps } }
    /// How many sleeps wait at the shut clock.
    public var waitingCount: Int { state.withLock { $0.waiting.count } }

    /// Sleeps after this wait at the shut clock.
    public func shut() { state.withLock { $0.open = false } }

    /// Opens the clock: every waiting sleep returns, and later ones return at once.
    public func open() {
        let woken = state.withLock { state -> [CheckedContinuation<Void, any Error>] in
            state.open = true
            let woken = state.waiting.values.map(\.continuation)
            for entry in state.waiting.values { state.elapsed += entry.duration }
            state.waiting = [:]
            return woken
        }
        for continuation in woken { continuation.resume() }
    }

    public func sleep(_ duration: Duration) async throws {
        let id = UUID()
        let passed = state.withLock { state -> Bool in
            state.sleeps.append(duration)
            if state.open { state.elapsed += duration }
            return state.open
        }
        if passed { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let canceled = state.withLock { state -> Bool in
                    if Task.isCancelled { return true }
                    if state.open {
                        state.elapsed += duration
                        continuation.resume()
                        return false
                    }
                    state.waiting[id] = (duration, continuation)
                    return false
                }
                if canceled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation = state.withLock { $0.waiting.removeValue(forKey: id)?.continuation }
            continuation?.resume(throwing: CancellationError())
        }
    }
}
