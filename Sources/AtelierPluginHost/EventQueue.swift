#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization

    /// What a program wrote, in order, handed to one waiter at a time. A reader thread pushes, the session's task waits
    /// with a timeout, and a canceled task is woken at once (`.silent`, which the session reads as the cancel). The
    /// queue holds at most `maxLines` lines and `maxBytes` bytes unread; past that `push` says so and the reader stops,
    /// so a program cannot make the host hold more than that (decision 970).
    final class EventQueue: Sendable {
        private struct State {
            var items: [ProgramEvent] = []
            var bytes = 0
            var waiter: CheckedContinuation<ProgramEvent, Never>?
            var generation = 0
            var timer: DispatchWorkItem?
        }

        private let state = Mutex(State())
        private let maxLines: Int
        private let maxBytes: Int

        init(
            maxLines: Int = PluginCeilings.programMaxQueuedLines, maxBytes: Int = PluginCeilings.programMaxQueuedBytes
        ) {
            self.maxLines = maxLines
            self.maxBytes = maxBytes
        }

        /// Adds `event`. A line that would pass the caps is not added and the queue gets `.overflow` in its place; the
        /// answer is false then, and the reader must stop.
        @discardableResult
        func push(_ event: ProgramEvent) -> Bool {
            var accepted = true
            let resume = state.withLock { state -> (CheckedContinuation<ProgramEvent, Never>, ProgramEvent)? in
                var event = event
                if case .line(let data) = event, state.waiter == nil,
                    state.items.count >= maxLines || state.bytes + data.count > maxBytes
                {
                    event = .overflow
                    accepted = false
                }
                if let waiter = state.waiter {
                    state.waiter = nil
                    state.timer?.cancel()
                    state.timer = nil
                    return (waiter, event)
                }
                if case .line(let data) = event { state.bytes += data.count }
                state.items.append(event)
                return nil
            }
            resume?.0.resume(returning: resume!.1)
            return accepted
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
                        if !state.items.isEmpty {
                            let event = state.items.removeFirst()
                            if case .line(let data) = event { state.bytes -= data.count }
                            return event
                        }
                        state.waiter = continuation
                        let timer = DispatchWorkItem { [self] in expire(generation) }
                        state.timer = timer
                        DispatchQueue.global().asyncAfter(deadline: .now() + max(seconds, 0), execute: timer)
                        return nil
                    }
                    if let ready {
                        continuation.resume(returning: ready)
                        return
                    }
                    if Task.isCancelled { expire(generation) }
                }
            } onCancel: {
                expire(generation)
            }
        }

        private func expire(_ generation: Int) {
            let resume = state.withLock { state -> CheckedContinuation<ProgramEvent, Never>? in
                guard state.generation == generation, let waiter = state.waiter else { return nil }
                state.waiter = nil
                state.timer?.cancel()
                state.timer = nil
                return waiter
            }
            resume?.resume(returning: .silent)
        }
    }
#endif
