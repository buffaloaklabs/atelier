import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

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

    /// A wait canceled before its turn gives the turn back (decision 1016): the next caller waits one interval, not one
    /// for every caller that gave up.
    @Test func aCanceledWaitGivesItsTurnBack() async throws {
        let clock = FakeClock()
        let giveUp = Mutex(false)
        let pacer = RequestPacer(
            requestsPerSecond: 1, now: { clock.now },
            sleep: { duration in
                if giveUp.withLock({ $0 }) { throw CancellationError() }
                clock.sleep(duration)
            })
        try await pacer.wait()
        giveUp.withLock { $0 = true }
        for _ in 0..<5 { await #expect(throws: CancellationError.self) { try await pacer.wait() } }
        giveUp.withLock { $0 = false }
        try await pacer.wait()
        try await pacer.wait()
        #expect(clock.sleeps == [.seconds(1), .seconds(1)])
    }

    /// Decision 1790: one pacer per plugin from one `PluginPacers`, a new one when an update changes the rate, and
    /// nothing shared between two of them.
    @Test func eachPluginHasOnePacerPerTable() {
        let pacers = PluginPacers()
        let first = pacers.pacer(for: "example-a", requestsPerSecond: 2)
        #expect(pacers.pacer(for: "example-a", requestsPerSecond: 2) === first)
        #expect(pacers.pacer(for: "example-b", requestsPerSecond: 2) !== first)
        #expect(PluginPacers().pacer(for: "example-a", requestsPerSecond: 2) !== first)
        let slower = pacers.pacer(for: "example-a", requestsPerSecond: 1)
        #expect(slower !== first && slower.requestsPerSecond == 1)
        #expect(pacers.pacer(for: "example-a", requestsPerSecond: 1) === slower)
        // A rate over the host's ceiling is the ceiling each time.
        let clamped = pacers.pacer(for: "example-b", requestsPerSecond: 50)
        #expect(pacers.pacer(for: "example-b", requestsPerSecond: 80) === clamped)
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
