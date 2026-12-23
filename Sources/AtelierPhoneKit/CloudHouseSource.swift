import AtelierStudio
import Foundation

/// The houses in Drawing Room's own iCloud Drive folder, listed by a metadata query (decision 1468).
///
/// The query knows files this device has never downloaded, which the file system may not list, and reports another
/// device's changes. iOS does not download a newer version of a file on its own, so `fetch` asks for every file whose
/// copy here is not the current one.
public final class CloudHouseSource: HouseSource {
    public var onChange: (@MainActor () -> Void)?

    private static let poll: Duration = .milliseconds(300)
    /// How many polls a fetch makes with nothing arriving before it gives up: 45 seconds of the app running. Time the
    /// app is suspended does not count.
    private static let stall = 150
    /// How many polls pass before a listed download error counts: an earlier try's error can still be listed.
    private static let settling = 20

    private struct Entry {
        /// The file as the query names it.
        var url: URL
        var changed: Date
        var isCurrent: Bool
        var percent: Double
        var failed: Bool
    }

    private let container: any AppCloudContainer
    private let query = NSMetadataQuery()
    private var observers: [any NSObjectProtocol] = []
    private var started = false
    private var gathered = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Every file, by `PathKey`.
    private var listing: [String: Entry] = [:]
    /// The files a fetch gave up on, which may still arrive.
    private var awaited: Set<String> = []

    public init(container: any AppCloudContainer = SystemAppCloudContainer()) {
        self.container = container
    }

    public func houses() async -> [URL]? {
        // Finding the container first is what lets the query see it.
        guard await container.documentsFolder() != nil else { return nil }
        await start()
        return HouseIndex.houses(among: listing.values.map(\.url))
    }

    public func files(in folder: URL) -> [URL] {
        let prefix = PathKey.of(folder) + "/"
        return listing.filter { $0.key.hasPrefix(prefix) }.map(\.value.url)
    }

    public func isHere(_ file: URL) -> Bool {
        let status = Self.status(listing[PathKey.of(file)]?.url ?? file)
        return status == .current || status == .downloaded
    }

    public func isCurrent(_ file: URL) -> Bool {
        Self.isCurrent(listing[PathKey.of(file)]?.url ?? file)
    }

    public func version(of file: URL) -> Date? {
        listing[PathKey.of(file)]?.changed
    }

    /// Starts the query once and waits for its first listing.
    private func start() async {
        if !started {
            started = true
            query.searchScopes = [NSMetadataQueryUbiquitousDocumentsScope]
            query.predicate = NSPredicate(format: "%K LIKE '*'", NSMetadataItemFSNameKey)
            query.notificationBatchingInterval = 1
            for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
                observers.append(
                    NotificationCenter.default.addObserver(forName: name, object: query, queue: .main) {
                        [weak self] _ in
                        MainActor.assumeIsolated { self?.listed() }
                    })
            }
            query.start()
        }
        guard !gathered else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func listed() {
        let before = listing
        listing = entries()
        guard gathered else {
            gathered = true
            for continuation in waiting { continuation.resume() }
            waiting = []
            return
        }
        let arrived = awaited.filter { listing[$0].map { Self.isCurrent($0.url) } ?? true }
        awaited.subtract(arrived)
        // A file that was current and is not has a newer version in iCloud, whether or not its date has moved yet. A
        // download alone is not a change.
        let changed =
            listing.count != before.count
            || listing.contains { key, entry in
                guard let old = before[key] else { return true }
                return old.changed != entry.changed || (old.isCurrent && !entry.isCurrent)
            }
        if changed || !arrived.isEmpty { onChange?() }
    }

    private func entries() -> [String: Entry] {
        query.disableUpdates()
        defer { query.enableUpdates() }
        var entries: [String: Entry] = [:]
        for case let item as NSMetadataItem in query.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            entries[PathKey.of(url)] = Entry(
                url: url,
                changed: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast,
                isCurrent: status == NSMetadataUbiquitousItemDownloadingStatusCurrent,
                percent: item.value(forAttribute: NSMetadataUbiquitousItemPercentDownloadedKey) as? Double ?? 0,
                failed: item.value(forAttribute: NSMetadataUbiquitousItemDownloadingErrorKey) != nil)
        }
        return entries
    }

    public func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> Fetched {
        let wanted = files.map { (file: $0, key: PathKey.of($0)) }
        var pending = Set(wanted.compactMap { listing[$0.key].map { Self.isCurrent($0.url) } == false ? $0.key : nil })
        var gaveUp = Set(wanted.map(\.key).filter { listing[$0] == nil })
        let asked = pending.count
        progress(files.count - gaveUp.count - pending.count)
        for key in pending {
            guard let url = listing[key]?.url else { continue }
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
            } catch {
                pending.remove(key)
                gaveUp.insert(key)
            }
        }

        var brought = 0
        var arrived = -1.0
        var quiet = 0
        var polls = 0
        while !pending.isEmpty, !Task.isCancelled {
            let now = entries()
            for key in pending {
                if let entry = now[key] {
                    if Self.isCurrent(entry.url) {
                        pending.remove(key)
                        brought += 1
                    } else if entry.failed, polls > Self.settling {
                        pending.remove(key)
                        gaveUp.insert(key)
                    }
                } else {
                    // Deleted or renamed meanwhile.
                    pending.remove(key)
                    gaveUp.insert(key)
                }
            }
            progress(files.count - gaveUp.count - pending.count)
            // Both a file finishing and a large one growing count as something arriving.
            let amount = Double(asked - pending.count) * 100 + pending.reduce(0) { $0 + (now[$1]?.percent ?? 0) }
            quiet = amount == arrived ? quiet + 1 : 0
            arrived = amount
            polls += 1
            if pending.isEmpty || quiet > Self.stall { break }
            try? await Task.sleep(for: Self.poll)
        }
        gaveUp.formUnion(pending)
        // An older copy still here is better than none: offline, the phone shows the house as it last saw it.
        let unfinished = wanted.filter { gaveUp.contains($0.key) }.map(\.file)
        let outdated = unfinished.filter(isHere)
        let kept = Set(outdated)
        // `listed` tells when one of these arrives. A canceled fetch has a newer one after it.
        if !Task.isCancelled { awaited.formUnion(gaveUp.filter { listing[$0] != nil }) }
        return Fetched(absent: unfinished.filter { !kept.contains($0) }, outdated: outdated, brought: brought)
    }

    private static func status(_ url: URL) -> URLUbiquitousItemDownloadingStatus? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?
            .ubiquitousItemDownloadingStatus
    }

    private static func isCurrent(_ url: URL) -> Bool { status(url) == .current }
}
