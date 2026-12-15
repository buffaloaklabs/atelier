import Foundation
import Synchronization

@testable import AtelierStudio

/// A clock the tests move: it advances only when something sleeps on it, and the sleeps are recorded.
final class FakeClock: Sendable {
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

    func pacer(requestsPerSecond: Double = 10) -> RequestPacer {
        RequestPacer(requestsPerSecond: requestsPerSecond, now: { self.now }, sleep: { self.sleep($0) })
    }
}

/// A temporary folder removed by the caller.
func pluginTestFolder(_ name: String = "plugin-test") throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
