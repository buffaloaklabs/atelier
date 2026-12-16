#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization

    /// What a program wrote, in order, handed to one waiter at a time. A reader thread pushes, the session's task waits
    /// with a timeout, and a canceled task is woken at once (`.silent`, which the session reads as the cancel).
    final class EventQueue: Sendable {
        private struct State {
            var items: [ProgramEvent] = []
            var waiter: CheckedContinuation<ProgramEvent, Never>?
            var generation = 0
        }

        private let state = Mutex(State())

        func push(_ event: ProgramEvent) {
            let resume = state.withLock { state -> CheckedContinuation<ProgramEvent, Never>? in
                if let waiter = state.waiter {
                    state.waiter = nil
                    return waiter
                }
                state.items.append(event)
                return nil
            }
            resume?.resume(returning: event)
        }

        /// The next event, or `.silent` after `seconds` or when the task is canceled.
        func next(within seconds: Double) async -> ProgramEvent {
            if Task.isCancelled { return .silent }
            let generation = state.withLock { state -> Int in
                state.generation += 1
                return state.generation
            }
            return await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<ProgramEvent, Never>) in
                    let ready = state.withLock { state -> ProgramEvent? in
                        if !state.items.isEmpty { return state.items.removeFirst() }
                        state.waiter = continuation
                        return nil
                    }
                    if let ready {
                        continuation.resume(returning: ready)
                        return
                    }
                    if Task.isCancelled { expire(generation) }
                    Task { [self] in
                        try? await Task.sleep(for: .seconds(max(seconds, 0)))
                        expire(generation)
                    }
                }
            } onCancel: {
                expire(generation)
            }
        }

        private func expire(_ generation: Int) {
            let resume = state.withLock { state -> CheckedContinuation<ProgramEvent, Never>? in
                guard state.generation == generation, let waiter = state.waiter else { return nil }
                state.waiter = nil
                return waiter
            }
            resume?.resume(returning: .silent)
        }
    }
#endif
