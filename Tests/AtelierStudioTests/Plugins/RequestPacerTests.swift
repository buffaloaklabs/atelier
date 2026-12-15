import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A clock the tests move: it advances only when the pacer sleeps, and the sleeps are recorded.
private final class FakeClock: Sendable {
    private let state = Mutex((elapsed: Duration.zero, sleeps: [Duration]()))
    let start = ContinuousClock.now

    var now: ContinuousClock.Instant { start + state.withLock { $0.elapsed } }
    var sleeps: [Duration] { state.withLock { $0.sleeps } }

    func sleep(_ duration: Duration) {
        state.withLock {
            $0.sleeps.append(duration)
            $0.elapsed += duration
        }
    }
}

@Suite("RequestPacer")
struct RequestPacerTests {
    @Test func paceSpacesRequests() async throws {
        let clock = FakeClock()
        let pacer = RequestPacer(requestsPerSecond: 2, now: { clock.now }, sleep: { clock.sleep($0) })
        for _ in 0..<3 { try await pacer.wait() }
        #expect(clock.sleeps == [.milliseconds(500), .milliseconds(500)])
    }

    @Test func aTenPerSecondCeilingIsNotExceededByARateOfTwenty() async throws {
        let clock = FakeClock()
        let pacer = RequestPacer(requestsPerSecond: 20, now: { clock.now }, sleep: { clock.sleep($0) })
        #expect(pacer.requestsPerSecond == PluginCeilings.requestsPerSecond)
        for _ in 0..<3 { try await pacer.wait() }
        #expect(clock.sleeps == [.milliseconds(100), .milliseconds(100)])
    }

    @Test func aRateThatIsNotPositiveTakesTheDefault() async throws {
        let pacer = RequestPacer(requestsPerSecond: 0)
        #expect(pacer.requestsPerSecond == PluginCeilings.defaultRequestsPerSecond)
    }

    @Test func timePassedCountsTowardTheInterval() async throws {
        let clock = FakeClock()
        let pacer = RequestPacer(requestsPerSecond: 1, now: { clock.now }, sleep: { clock.sleep($0) })
        try await pacer.wait()
        clock.sleep(.seconds(2))  // the request itself took longer than the interval
        try await pacer.wait()
        #expect(clock.sleeps == [.seconds(2)])
    }
}
