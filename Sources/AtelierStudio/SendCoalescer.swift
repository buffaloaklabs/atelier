import Foundation

/// At most one send in flight; while one is, only the latest payload submitted waits, and it goes next (decision
/// 526). The anchored session sends each committed edit through one, so a burst of edits sends the first and the last.
@MainActor
public final class SendCoalescer<Payload: Sendable> {
    private let send: @MainActor (Payload) async -> Void
    private var waiting: Payload?
    private var inFlight: Task<Void, Never>?
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    public init(send: @escaping @MainActor (Payload) async -> Void) {
        self.send = send
    }

    /// Whether a send is in flight.
    public var isSending: Bool { inFlight != nil }

    /// Sends `payload` now when idle; else it waits, in place of any payload waiting before it.
    public func submit(_ payload: Payload) {
        if inFlight != nil {
            waiting = payload
        } else {
            start(payload)
        }
    }

    /// Drops the waiting payload; the one in flight finishes, and nothing follows it.
    public func cancel() {
        waiting = nil
    }

    /// Returns once nothing is in flight or waiting.
    public func waitUntilIdle() async {
        guard inFlight != nil else { return }
        await withCheckedContinuation { idleWaiters.append($0) }
    }

    private func start(_ payload: Payload) {
        inFlight = Task { [send] in
            await send(payload)
            self.finished()
        }
    }

    private func finished() {
        inFlight = nil
        if let next = waiting {
            waiting = nil
            start(next)
        } else {
            let waiters = idleWaiters
            idleWaiters = []
            for waiter in waiters { waiter.resume() }
        }
    }
}
