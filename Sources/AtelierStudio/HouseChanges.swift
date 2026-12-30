import AtelierCore
import Foundation
import Synchronization

/// What changed in the house's folder, as the window acts on it (decision 754): the room list (`house.json`), one
/// room's own files (`room.json`, `project.json`, anything else in its package but its layouts and history), one
/// variant's layout, or one room's history.
public enum HouseChange: Sendable, Hashable {
    case roomList
    /// The piece catalog: `pieces/catalog.json` or a model under `pieces/models/` (decision 757).
    case pieces
    case room(slug: String)
    case variant(slug: String, variant: String)
    /// A room's `history.jsonl`, which the inspector's History group reads (decision 1527). No layout is read again for
    /// it.
    case history(slug: String)

    /// The change a changed file at `path` makes, in the house at `house` whose listed rooms are `rooms`; `nil` for a
    /// file nothing reads: a conflict copy (decision 752), a hidden temporary file or lock, and anything outside
    /// the house's rooms and `house.json`. A package the house does not list counts as the room list, which offers it for
    /// Add Back. A layout file is named
    /// by the variant its room's manifest gives it; one the manifest does not name yet is a change to the room.
    public static func classify(_ path: URL, in house: URL, rooms: [HouseRoom]) -> HouseChange? {
        let base = house.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let components = path.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        guard components.count > base.count, Array(components.prefix(base.count)) == base else { return nil }
        let relative = Array(components.dropFirst(base.count))
        let name = relative.last ?? ""
        if name.hasPrefix(".") { return nil }
        if relative == [House.manifestFile] { return .roomList }
        // iCloud's copy of `house.json`, which the sidebar shows (decision 757).
        if relative.count == 1, ConflictCopies.originalName(of: name) == House.manifestFile { return .roomList }
        let package = relative[0]
        if package == "pieces" {
            guard relative.count > 1 else { return .pieces }
            let folder = house.appending(path: relative.dropLast().joined(separator: "/"))
            if let original = ConflictCopies.originalName(of: name),
                FileManager.default.fileExists(atPath: folder.appending(path: original).path)
            {
                return nil
            }
            return .pieces
        }
        guard package.hasSuffix(".\(House.packageExtension)") else { return nil }
        let slug = String(package.dropLast(House.packageExtension.count + 1))
        guard let room = rooms.first(where: { $0.slug == slug }) else {
            return relative.count == 1 && HouseManifest.isValidSlug(slug) ? .roomList : nil
        }
        guard relative.count > 1 else { return .room(slug: slug) }
        let folder = relative.count > 2 ? room.url.appending(path: relative[1]) : room.url
        if let original = ConflictCopies.originalName(of: name),
            FileManager.default.fileExists(atPath: folder.appending(path: original).path)
        {
            return nil
        }
        if relative == [package, "history.jsonl"] { return .history(slug: slug) }
        if relative.count == 3, relative[1] == "designs" {
            let file = "designs/\(name)"
            let manifest = try? ProjectStore(url: room.url).manifest()
            if let variant = manifest?.variants.first(where: { $0.file == file }) {
                return .variant(slug: slug, variant: variant.name)
            }
        }
        return .room(slug: slug)
    }
}

/// Tells the window when files in the house's folder change, whether another Mac changed them through iCloud Drive or
/// this one did (decision 754). The studio sets `SystemHouseWatcher`; tests use `StandInHouseWatcher`, so no test
/// presents a real folder (`noTestNamesALiveCloudOrCoordinator`).
public protocol HouseChangeWatching: Sendable {
    /// Starts calling `onChange` with each change, on a queue of the watcher's own.
    func start(_ onChange: @escaping @Sendable (HouseChange) -> Void)
    func stop()
}

/// The house folder presented with `NSFilePresenter`: every subitem change iCloud Drive or another coordinated writer
/// reports, gathered over `coalescing` and classified then, each change once.
public final class SystemHouseWatcher: NSObject, NSFilePresenter, HouseChangeWatching, @unchecked Sendable {
    private let house: House
    private let coalescing: Duration
    private let queue: OperationQueue
    private struct State {
        var onChange: (@Sendable (HouseChange) -> Void)?
        var changed: [URL] = []
        var flushScheduled = false
    }
    private let state = Mutex(State())

    public init(house: House, coalescing: Duration = .milliseconds(500)) {
        self.house = house
        self.coalescing = coalescing
        queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "House watcher"
    }

    public var presentedItemURL: URL? { house.url }
    public var presentedItemOperationQueue: OperationQueue { queue }

    public func start(_ onChange: @escaping @Sendable (HouseChange) -> Void) {
        let first = state.withLock { state in
            defer { state.onChange = onChange }
            return state.onChange == nil
        }
        if first { NSFileCoordinator.addFilePresenter(self) }
    }

    public func stop() {
        let started = state.withLock { state in
            defer { state.onChange = nil }
            return state.onChange != nil
        }
        if started { NSFileCoordinator.removeFilePresenter(self) }
    }

    public func presentedSubitemDidChange(at url: URL) { noticed(url) }
    public func presentedSubitemDidAppear(at url: URL) { noticed(url) }
    public func accommodatePresentedSubitemDeletion(at url: URL, completionHandler: @escaping (Error?) -> Void) {
        noticed(url)
        completionHandler(nil)
    }
    public func presentedSubitem(at oldURL: URL, didMoveTo newURL: URL) {
        noticed(oldURL)
        noticed(newURL)
    }

    private func noticed(_ url: URL) {
        let schedule = state.withLock { state -> Bool in
            state.changed.append(url)
            defer { state.flushScheduled = true }
            return !state.flushScheduled
        }
        guard schedule else { return }
        let delay = coalescing
        Task.detached { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self else { return }
            queue.addOperation { [weak self] in self?.flush() }
        }
    }

    private func flush() {
        let (paths, onChange) = state.withLock { state in
            defer {
                state.changed = []
                state.flushScheduled = false
            }
            return (state.changed, state.onChange)
        }
        guard let onChange else { return }
        let rooms = (try? house.rooms()) ?? []
        var seen: Set<HouseChange> = []
        for path in paths {
            guard let change = HouseChange.classify(path, in: house.url, rooms: rooms), seen.insert(change).inserted
            else { continue }
            onChange(change)
        }
    }
}

/// A watcher for tests: `post` calls the handler `start` was given, at once.
public final class StandInHouseWatcher: HouseChangeWatching {
    private let handler = Mutex<(@Sendable (HouseChange) -> Void)?>(nil)
    private let starts = Mutex(0)

    public init() {}

    public var isStarted: Bool { handler.withLock { $0 != nil } }
    /// How many times `start` was called.
    public var startCount: Int { starts.withLock { $0 } }

    public func start(_ onChange: @escaping @Sendable (HouseChange) -> Void) {
        handler.withLock { $0 = onChange }
        starts.withLock { $0 += 1 }
    }

    public func stop() {
        handler.withLock { $0 = nil }
    }

    public func post(_ change: HouseChange) {
        handler.withLock { $0 }?(change)
    }
}
