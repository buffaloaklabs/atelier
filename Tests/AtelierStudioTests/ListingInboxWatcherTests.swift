import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `ListingInboxWatcher` over a temporary folder: a write is noticed once changes stop, and nothing after `stop()`
/// (decision 502).
@Suite(.serialized)
struct ListingInboxWatcherTests {
    /// A count the watcher's callback adds to.
    final class Count: Sendable {
        let value = Mutex(0)
    }

    /// Polls `condition` every 20 ms until it holds or `timeout` passes.
    @MainActor
    private func waitUntil(timeout: Duration, _ condition: () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("the condition did not hold within \(timeout)")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test @MainActor func aFileWrittenToTheFolderIsNoticed() async throws {
        let folder = try temporaryDirectory().appending(path: "inbox")
        let seen = Count()
        let watcher = try ListingInboxWatcher(folder: folder, debounce: .milliseconds(50)) {
            seen.value.withLock { $0 += 1 }
        }
        defer { watcher.stop() }
        #expect(FileManager.default.fileExists(atPath: folder.path))
        try Data("{}".utf8).write(to: folder.appending(path: "a.json"))
        try await waitUntil(timeout: .seconds(5)) { seen.value.withLock { $0 } >= 1 }
    }

    @Test @MainActor func stopEndsTheCallbacks() async throws {
        let folder = try temporaryDirectory()
        let seen = Count()
        let watcher = try ListingInboxWatcher(folder: folder, debounce: .milliseconds(50)) {
            seen.value.withLock { $0 += 1 }
        }
        watcher.stop()
        try Data("{}".utf8).write(to: folder.appending(path: "a.json"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(seen.value.withLock { $0 } == 0)
        watcher.stop()
    }
}
