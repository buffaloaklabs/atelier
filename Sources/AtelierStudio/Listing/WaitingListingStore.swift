import Foundation

/// Send to Drawing Room's waiting list as the studio reads it, off the main actor (decision 509). Each refresh collects
/// the inbox, reads only the queue files that are new or changed since the last (a summary is kept per file, by its
/// size and modification date), sets aside a queue file that does not read, keeps one waiting product per page
/// address (decision 512), and reports each problem once while it lasts (decision 510).
public actor WaitingListingStore {
    /// What one refresh found.
    public struct Snapshot: Sendable, Equatable {
        /// Newest first.
        public var items: [WaitingListing]
        /// How many files sit in `catalog/queue/unreadable/`.
        public var unreadableCount: Int
        /// Problems not reported by an earlier refresh, one sentence each.
        public var newProblems: [String]

        public init(items: [WaitingListing] = [], unreadableCount: Int = 0, newProblems: [String] = []) {
            self.items = items
            self.unreadableCount = unreadableCount
            self.newProblems = newProblems
        }
    }

    /// A queue file's size and modification date: when both are unchanged, its summary is kept.
    private struct Stamp: Equatable {
        var size: Int64
        var modified: Date

        init?(_ file: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path),
                let size = attributes[.size] as? Int64, let modified = attributes[.modificationDate] as? Date
            else { return nil }
            self.size = size
            self.modified = modified
        }
    }

    /// Routes newly collected pages to the catalog plugins that read their sites (decision 999); each answer is a
    /// sentence for the page's row.
    public typealias Router = @Sendable (_ pages: [SentPage], _ now: Date) -> [UUID: String]

    public nonisolated let queue: ListingQueue
    private let read: ListingQueue.Reader
    private let route: Router?
    private let now: @Sendable () -> Date
    private var summaries: [String: (stamp: Stamp, listing: WaitingListing)] = [:]
    /// The problems the last refresh found, so one that lasts is reported once.
    private var lastProblems: Set<String> = []

    public init(queue: ListingQueue, route: Router? = nil, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(queue: queue, read: { ListingQueue.read($0) }, route: route, now: now)
    }

    init(
        queue: ListingQueue, read: @escaping ListingQueue.Reader, route: Router? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.queue = queue
        self.read = read
        self.route = route
        self.now = now
    }

    /// `catalog/queue/routing/`: one text file per routed page, `<id>.txt`, holding its row's sentence.
    private var notesFolder: URL { queue.queue.appending(path: "routing", directoryHint: .isDirectory) }

    private func removeNote(of id: UUID) {
        try? FileManager.default.removeItem(at: notesFolder.appending(path: "\(id.uuidString).txt"))
    }

    private func note(for id: UUID) -> String? {
        (try? String(contentsOf: notesFolder.appending(path: "\(id.uuidString).txt"), encoding: .utf8))
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Routes the pages collected just now, only they: a page already waiting was sent before any plugin installed
    /// since, so it is never routed (decision 999). Each sentence is kept beside the queue for the row.
    private func routeCollected(_ listings: [WaitingListing]) {
        guard let route, !listings.isEmpty else { return }
        var pages: [SentPage] = []
        for listing in listings {
            if case .success(let queued) = read(listing.file) {
                pages.append(SentPage(id: queued.id, page: queued.page, sentAt: queued.sentAt))
            }
        }
        let notes = route(pages, now())
        guard !notes.isEmpty else { return }
        try? FileManager.default.createDirectory(at: notesFolder, withIntermediateDirectories: true)
        for (id, text) in notes {
            try? Data(text.utf8).write(to: notesFolder.appending(path: "\(id.uuidString).txt"), options: .atomic)
        }
    }

    /// Collects the inbox and lists `catalog/queue/`.
    public func refresh() -> Snapshot {
        var problems: [String] = []
        let collection = queue.collect(read: read)
        problems += collection.problems
        routeCollected(collection.collected)
        for var listing in collection.collected {
            listing.catalogNote = note(for: listing.id)
            if let stamp = Stamp(listing.file) { summaries[listing.file.lastPathComponent] = (stamp, listing) }
        }
        var listed: [WaitingListing] = []
        var present: Set<String> = []
        for name in queueFileNames() {
            let file = queue.queue.appending(path: name)
            if let stamp = Stamp(file), let kept = summaries[name], kept.stamp == stamp,
                PieceCatalog.FileKind.of(file) == .regular
            {
                listed.append(kept.listing)
                present.insert(name)
                continue
            }
            switch read(file) {
            case .success(let queued):
                guard let url = queued.pageURL, let stamp = Stamp(file) else { continue }
                var listing = WaitingListing(queued, pageURL: url, file: file)
                listing.catalogNote = note(for: queued.id)
                summaries[name] = (stamp, listing)
                listed.append(listing)
                present.insert(name)
            case .failure(let problem):
                // Gone since it was listed, deleted by another Drawing Room: nothing to say.
                guard PieceCatalog.FileKind.of(file) != .missing else { continue }
                problems.append(queue.setAside(file, from: "catalog/queue/", because: problem.reason))
            }
        }
        summaries = summaries.filter { present.contains($0.key) }
        listed = keepingNewestPerAddress(listed, problems: &problems)
        listed.sort { $0.isNewer(than: $1) }
        let current = Set(problems)
        let newProblems = problems.filter { !lastProblems.contains($0) }
        lastProblems = current
        return Snapshot(items: listed, unreadableCount: queue.unreadableFiles().count, newProblems: newProblems)
    }

    /// The waiting product's page, read from its file; for the listing sheet's reading step.
    public func page(_ id: UUID) throws(PageLoadError) -> ProductPage {
        let file = queue.queue.appending(path: QueuedProductPage.fileName(for: id))
        switch read(file) {
        case .success(let queued): return queued.page
        case .failure(let problem):
            throw .unreachable("The waiting product's file could not be read: \(problem.reason)")
        }
    }

    /// Deletes the waiting products, then refreshes.
    public func remove(_ ids: [UUID]) -> (Snapshot, failures: [String]) {
        var failures: [String] = []
        for id in ids {
            do throws(ListingQueueError) {
                try queue.remove(id: id)
                removeNote(of: id)
            } catch {
                failures.append(error.description)
            }
        }
        return (refresh(), failures)
    }

    /// Deletes every file set aside as unreadable, then refreshes.
    public func removeUnreadableFiles() -> (Snapshot, failure: String?) {
        var failure: String?
        do throws(ListingQueueError) {
            try queue.removeUnreadableFiles()
        } catch {
            failure = error.description
        }
        return (refresh(), failure)
    }

    /// The names in `catalog/queue/` a waiting product may be kept under: `*.json`, not hidden.
    private func queueFileNames() -> [String] {
        guard PieceCatalog.FileKind.of(queue.queue) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: queue.queue.path)
        else { return [] }
        return names.filter { !$0.hasPrefix(".") && $0.hasSuffix(".json") }.sorted()
    }

    /// One waiting product per page address, the newest send (decision 512); the older ones' files are deleted.
    private func keepingNewestPerAddress(_ listed: [WaitingListing], problems: inout [String]) -> [WaitingListing] {
        var newest: [String: WaitingListing] = [:]
        for listing in listed {
            if let kept = newest[listing.address], kept.isNewer(than: listing) { continue }
            newest[listing.address] = listing
        }
        let kept = Set(newest.values.map(\.id))
        for listing in listed where !kept.contains(listing.id) {
            do throws(ListingQueueError) {
                try queue.remove(id: listing.id)
                summaries[listing.file.lastPathComponent] = nil
                removeNote(of: listing.id)
            } catch {
                problems.append("An earlier send of \(listing.address) could not be removed: \(error.description)")
            }
        }
        return listed.filter { kept.contains($0.id) }
    }
}
