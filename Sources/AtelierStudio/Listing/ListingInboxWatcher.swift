import Foundation
import Synchronization

/// Watches Send to Drawing Room's inbox folder while the app runs (decision 502): a dispatch source on the folder
/// calls `onChange` on the main queue once changes have stopped for `debounce`. The app also collects at launch and on
/// activation, which catch what was written while it was closed.
public final class ListingInboxWatcher: Sendable {
    private struct State {
        var generation = 0
        var stopped = false
    }

    /// The state the source's handler and `stop()` share, in a class so the handler can hold it.
    private final class Shared: Sendable {
        let state = Mutex(State())
    }

    private let source: any DispatchSourceFileSystemObject
    private let shared = Shared()

    /// Watches `folder` (`.write`, `.rename`, `.delete`), creating it when it is missing.
    public init(
        folder: URL, debounce: Duration = .milliseconds(300), onChange: @escaping @MainActor @Sendable () -> Void
    ) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let descriptor = open(folder.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW)
        guard descriptor >= 0 else {
            throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: folder.path])
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete],
            queue: DispatchQueue(label: "ListingInboxWatcher"))
        self.source = source
        let delay = DispatchTimeInterval.nanoseconds(
            Int(debounce.components.seconds) * 1_000_000_000 + Int(debounce.components.attoseconds / 1_000_000_000))
        let shared = self.shared
        source.setEventHandler {
            let generation = shared.state.withLock { state -> Int in
                state.generation += 1
                return state.generation
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let current = shared.state.withLock { !$0.stopped && $0.generation == generation }
                guard current else { return }
                MainActor.assumeIsolated { onChange() }
            }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    /// Ends the callbacks, including one waiting out its debounce.
    public func stop() {
        let wasStopped = shared.state.withLock { state -> Bool in
            defer { state.stopped = true }
            return state.stopped
        }
        if !wasStopped { source.cancel() }
    }

    deinit {
        stop()
    }
}
