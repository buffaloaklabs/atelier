import AtelierStudio
import Foundation

/// The houses in Drawing Room's own iCloud Drive folder, listed by a metadata query (decision 1468).
///
/// The query knows files this device has never downloaded, which the file system may not list, and reports another
/// device's changes. iOS does not download a newer version of a file on its own, so `fetch` asks for every file whose
/// copy here is not the current one.
public final class CloudHouseSource: HouseSource {
    public var onChange: (@MainActor () -> Void)?

    /// How long a fetch waits with nothing arriving before it gives up.
    private static let stall: Duration = .seconds(45)
    private static let poll: Duration = .milliseconds(300)

    private let container: any AppCloudContainer
    private let query = NSMetadataQuery()
    private var observers: [any NSObjectProtocol] = []
    private var started = false
    private var gathered = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Each file's content date as last listed, which tells a change from a download.
    private var listing: [URL: Date] = [:]

    public init(container: any AppCloudContainer = SystemAppCloudContainer()) {
        self.container = container
    }

    public func houses() async -> [URL]? {
        // Finding the container first is what lets the query see it.
        guard await container.documentsFolder() != nil else { return nil }
        await start()
        return HouseIndex.houses(among: Array(listing.keys))
    }

    public func files(in folder: URL) -> [URL] {
        let prefix = folder.standardizedFileURL.path + "/"
        return listing.keys.filter { $0.path.hasPrefix(prefix) }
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
        listing = [:]
        for item in items() {
            listing[item.url] = item.changed
        }
        if gathered {
            if listing != before { onChange?() }
        } else {
            gathered = true
            for continuation in waiting { continuation.resume() }
            waiting = []
        }
    }

    private struct Item {
        var url: URL
        var changed: Date
        var isCurrent: Bool
        var percent: Double
        var failed: Bool
    }

    private func items() -> [Item] {
        query.disableUpdates()
        defer { query.enableUpdates() }
        return query.results.compactMap { result in
            guard let item = result as? NSMetadataItem,
                let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL
            else { return nil }
            let status = item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String
            return Item(
                url: url.standardizedFileURL,
                changed: item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast,
                isCurrent: status == NSMetadataUbiquitousItemDownloadingStatusCurrent,
                percent: item.value(forAttribute: NSMetadataUbiquitousItemPercentDownloadedKey) as? Double ?? 0,
                failed: item.value(forAttribute: NSMetadataUbiquitousItemDownloadingErrorKey) != nil)
        }
    }

    public func fetch(_ files: [URL], progress: @escaping @MainActor (Int) -> Void) async -> [URL] {
        let known = files.filter { listing[$0.standardizedFileURL] != nil }
        var missing = files.filter { listing[$0.standardizedFileURL] == nil }
        var pending = known.filter { !Self.isCurrent($0) }
        progress(known.count - pending.count)
        for file in pending {
            do {
                try FileManager.default.startDownloadingUbiquitousItem(at: file)
            } catch {
                missing.append(file)
            }
        }
        let refused = Set(missing)
        pending.removeAll { refused.contains($0) }

        let clock = ContinuousClock()
        var lastArrival = clock.now
        var arrived = -1.0
        while !pending.isEmpty, !Task.isCancelled {
            pending.removeAll(where: Self.isCurrent)
            progress(known.count - pending.count)
            if pending.isEmpty { break }
            let waited = Set(pending.map(\.standardizedFileURL))
            let listed = items().filter { waited.contains($0.url) }
            let failed = Set(listed.filter(\.failed).map(\.url))
            missing += pending.filter { failed.contains($0.standardizedFileURL) }
            pending.removeAll { failed.contains($0.standardizedFileURL) }
            // Both a file finishing and a large one growing count as something arriving.
            let amount = Double(known.count - pending.count) * 100 + listed.map(\.percent).reduce(0, +)
            if amount != arrived {
                arrived = amount
                lastArrival = clock.now
            }
            if clock.now - lastArrival > Self.stall { break }
            try? await Task.sleep(for: Self.poll)
        }
        // An older copy still here is better than none: offline, the phone shows the house as it last saw it.
        return (missing + pending).filter { !Self.isHere($0) }
    }

    private static func status(_ url: URL) -> URLUbiquitousItemDownloadingStatus? {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return (try? fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?
            .ubiquitousItemDownloadingStatus
    }

    private static func isCurrent(_ url: URL) -> Bool { status(url) == .current }

    private static func isHere(_ url: URL) -> Bool {
        let status = status(url)
        return status == .current || status == .downloaded
    }
}
