import Foundation
import Synchronization

/// Watches Send to Drawing Room's inbox folder while the app runs (decision 502): a dispatch source on the folder
/// calls `onChange` on the main queue once changes have stopped for `debounce`. The app also collects at launch and on
/// activation, which catch what was written while it was closed. When the folder is deleted or replaced, the watcher
/// creates it again and watches the new one; when it cannot, `onFailure` says why, once (decision 513).
public final class ListingInboxWatcher: Sendable {
    private struct State {
        var generation = 0
        var stopped = false
        var source: (any DispatchSourceFileSystemObject)?
    }

    /// What the source's handler, a re-arm and `stop()` share, in a class so the handler can hold it.
    private final class Shared: Sendable {
        let state = Mutex(State())
        let folder: URL
        let delay: DispatchTimeInterval
        let queue = DispatchQueue(label: "ListingInboxWatcher")
        let onChange: @MainActor @Sendable () -> Void
        let onFailure: @MainActor @Sendable (String) -> Void

        init(
            folder: URL, delay: DispatchTimeInterval, onChange: @escaping @MainActor @Sendable () -> Void,
            onFailure: @escaping @MainActor @Sendable (String) -> Void
        ) {
            self.folder = folder
            self.delay = delay
            self.onChange = onChange
            self.onFailure = onFailure
        }

        /// Creates the folder when it is missing and starts a source on it, replacing any earlier one.
        func arm() throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let descriptor = open(folder.path, O_EVTONLY | O_DIRECTORY | O_NOFOLLOW)
            guard descriptor >= 0 else {
                throw CocoaError(.fileReadNoPermission, userInfo: [NSFilePathErrorKey: folder.path])
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: queue)
            // The handler holds its source until it is canceled, which `stop()`, a re-arm or a failure always does.
            source.setEventHandler { [weak self] in
                self?.handle(source.data)
            }
            source.setCancelHandler { close(descriptor) }
            let (armed, previous) = state.withLock { state -> (Bool, (any DispatchSourceFileSystemObject)?) in
                guard !state.stopped else { return (false, nil) }
                defer { state.source = source }
                return (true, state.source)
            }
            previous?.cancel()
            source.resume()
            if !armed { source.cancel() }
        }

        /// A change: when the folder itself went away, a new source on a new folder; then the debounced callback.
        private func handle(_ event: DispatchSource.FileSystemEvent) {
            if !event.isDisjoint(with: [.delete, .rename]) {
                do {
                    try arm()
                } catch {
                    let reason =
                        "Drawing Room stopped watching for products sent from Safari: \(error.localizedDescription)"
                    let stopped = state.withLock { state -> Bool in
                        defer { state.stopped = true }
                        return state.stopped
                    }
                    if !stopped {
                        state.withLock { $0.source }?.cancel()
                        DispatchQueue.main.async { MainActor.assumeIsolated { self.onFailure(reason) } }
                    }
                }
            }
            let generation = state.withLock { state -> Int in
                state.generation += 1
                return state.generation
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let current = self.state.withLock { !$0.stopped && $0.generation == generation }
                guard current else { return }
                MainActor.assumeIsolated { self.onChange() }
            }
        }
    }

    private let shared: Shared

    /// Watches `folder` (`.write`, `.rename`, `.delete`), creating it when it is missing; throws when it cannot start.
    public init(
        folder: URL, debounce: Duration = .milliseconds(300), onChange: @escaping @MainActor @Sendable () -> Void,
        onFailure: @escaping @MainActor @Sendable (String) -> Void = { _ in }
    ) throws {
        let delay = DispatchTimeInterval.nanoseconds(
            Int(debounce.components.seconds) * 1_000_000_000 + Int(debounce.components.attoseconds / 1_000_000_000))
        shared = Shared(folder: folder, delay: delay, onChange: onChange, onFailure: onFailure)
        try shared.arm()
    }

    /// Ends the callbacks, including one waiting out its debounce.
    public func stop() {
        let source = shared.state.withLock { state -> (any DispatchSourceFileSystemObject)? in
            defer {
                state.stopped = true
                state.source = nil
            }
            return state.stopped ? nil : state.source
        }
        source?.cancel()
    }

    deinit {
        stop()
    }
}
