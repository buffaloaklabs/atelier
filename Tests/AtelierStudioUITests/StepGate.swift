/// A gate one task waits at until another opens it. The wait suspends, so it holds no thread of the pool the test's
/// other tasks run on, as a semaphore's does (decision 1507). One waiter at a time; opened first, it lets the waiter
/// through at once.
final class StepGate: Sendable {
    private let stream: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    init() { (stream, continuation) = AsyncStream.makeStream(of: Void.self) }

    func open() { continuation.finish() }

    /// Returns once the gate is open, or the waiting task is canceled.
    func wait() async {
        for await _ in stream {}
    }
}
