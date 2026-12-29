import AtelierTestSupport
import Synchronization
import Testing

struct WaitTests {
    @Test func aWaitEndsWhenItsEventComes() async throws {
        let happened = Mutex(false)
        let work = Task { happened.withLock { $0 = true } }
        try await Wait.until("the made-up event") { happened.withLock { $0 } }
        await work.value
    }

    @Test func aWaitThatRunsOutNamesWhatItWaitedFor() async throws {
        let thrown = await #expect(throws: WaitTimedOut.self) {
            try await Wait.until("the made-up quit", within: .milliseconds(30)) { false }
        }
        let error = try #require(thrown)
        #expect(error.what == "the made-up quit")
        #expect("\(error)".contains("for the made-up quit, and it did not happen"))
    }

    @Test func aCanceledTestEndsItsWait() async {
        let waiting = Task { try await Wait.until("an event that never comes") { false } }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    /// A task that ignores its cancel fails the test instead of holding it.
    @Test func aTaskThatIgnoresItsCancelIsNamed() async throws {
        let released = Mutex(false)
        let deaf = Task { while !released.withLock({ $0 }) { try? await Task.sleep(for: .milliseconds(5)) } }
        defer { released.withLock { $0 = true } }
        deaf.cancel()
        await #expect(throws: WaitTimedOut.self) {
            try await Wait.value(of: deaf, "the canceled task", within: .milliseconds(30))
        }
    }

    @Test func aTasksValueAndErrorComeThrough() async throws {
        #expect(try await Wait.value(of: Task { 7 }, "the number") == 7)
        await #expect(throws: CancellationError.self) {
            try await Wait.value(of: Task<Int, any Error> { throw CancellationError() }, "the failure")
        }
    }
}
