import AtelierCore
import Foundation

/// A product's page read, or asked for, in bulk that gave no size (decision 2141): kept so that
/// `atelier suggestions sizes` does not ask for it again too soon. A page that gave one has a `PageSizeRecord` instead.
public struct PageAttempt: Codable, Sendable, Equatable {
    public enum Outcome: String, Codable, Sendable {
        /// The page was read and states no size.
        case noSize
        /// The store has no such page: 404 or 410.
        case gone
        /// The store refused it: 401, 403 or a page shown in place of the product.
        case refused
        /// It did not load.
        case failed
    }

    public var source: String
    public var itemID: String
    public var pageURL: String
    public var outcome: Outcome
    public var readAt: Date

    public init(source: String, itemID: String, pageURL: String, outcome: Outcome, readAt: Date) {
        self.source = source
        self.itemID = itemID
        self.pageURL = pageURL
        self.outcome = outcome
        self.readAt = readAt
    }

    public var key: PageSizeKey { PageSizeKey(source: source, itemID: itemID) }

    /// How long a page with no size stands when its source's terms set no refresh days.
    public static let defaultDays = 30

    /// Whether the page is not asked for again yet: it had no size, or was gone, less than `refreshDays` ago. A refused
    /// or failed page may be asked for at once, after the pages never tried.
    public func stands(refreshDays: Int?, now: Date) -> Bool {
        guard outcome == .noSize || outcome == .gone else { return false }
        return now < readAt.addingTimeInterval(Double(refreshDays ?? Self.defaultDays) * 86_400)
    }
}

/// `page-attempts.json`, rewritten whole under the index's lock.
struct PageAttemptsFile: Codable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var attempts: [PageAttempt]
}

/// The entries `products.json` lists, read again only when the file has changed: a bulk read asks after every page,
/// and the file is tens of megabytes.
struct ListedEntries {
    private var identity: [Int]?
    private var keys: Set<PageSizeKey> = []

    /// The keys listed now. The caller holds the index's lock.
    mutating func current(in store: SuggestionStore) throws(SuggestionStoreError) -> Set<PageSizeKey> {
        var status = stat()
        let found = stat(store.productsFile.path, &status) == 0
        // Every write is a rename of a new file, so its inode changes with it.
        let identity =
            found
            ? [Int(status.st_ino), Int(status.st_size), status.st_mtimespec.tv_sec, status.st_mtimespec.tv_nsec] : []
        if identity != self.identity {
            keys = Set(try store.products().flatMap { $0.sources.map(PageSizeKey.init) })
            self.identity = identity
        }
        return keys
    }
}

extension SuggestionStore {
    public var pageAttemptsFile: URL { root.appending(path: "page-attempts.json") }

    /// Every page read or asked for in bulk with no size to show for it; none before the first.
    public func pageAttempts() throws(SuggestionStoreError) -> [PageAttempt] {
        struct Version: Decodable { var schemaVersion: Int }
        let path = pageAttemptsFile.path
        guard FileManager.default.fileExists(atPath: path) else { return [] }
        do {
            let data = try Data(contentsOf: pageAttemptsFile)
            let version = try JSONDecoder().decode(Version.self, from: data).schemaVersion
            if version > PageAttemptsFile.currentSchemaVersion {
                throw SuggestionStoreError.newerVersion(path: path, version: version)
            }
            return try ContractCoding.decoder.decode(PageAttemptsFile.self, from: data).attempts
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unreadable(path: path, reason: error.localizedDescription)
        }
    }

    /// Keeps what one page gave the products that share it, under one hold of the index's lock and merged into what
    /// the files hold now, so a size the app reads meanwhile stays (decision 2142): each record in place of its key's
    /// earlier one, with the key's attempt dropped, and each attempt in place of its key's earlier one. An entry no
    /// product lists any more is left out (decision 987). Returns how many sizes were kept.
    @discardableResult
    func recordPage(
        sizes: [PageSizeRecord], attempts: [PageAttempt], listed: inout ListedEntries
    ) throws(SuggestionStoreError) -> Int {
        try locked { () throws(SuggestionStoreError) -> Int in
            let keys = try listed.current(in: self)
            let sizes = sizes.filter { keys.contains($0.key) }
            let attempts = attempts.filter { keys.contains($0.key) }
            if !sizes.isEmpty {
                let replaced = Set(sizes.map(\.key))
                try writePageSizes(try pageSizes().filter { !replaced.contains($0.key) } + sizes)
            }
            let settled = Set(sizes.map(\.key)).union(attempts.map(\.key))
            let earlier = try pageAttempts()
            let kept = earlier.filter { !settled.contains($0.key) } + attempts
            if !attempts.isEmpty || kept.count != earlier.count { try writePageAttempts(kept) }
            return sizes.count
        }
    }

    /// Drops the attempts whose keys `drop` names and returns how many went. The caller holds the lock.
    func removePageAttemptsLocked(where drop: (PageSizeKey) -> Bool) throws(SuggestionStoreError) -> Int {
        let attempts = try pageAttempts()
        let kept = attempts.filter { !drop($0.key) }
        guard kept.count < attempts.count else { return 0 }
        try writePageAttempts(kept)
        return attempts.count - kept.count
    }

    private func writePageAttempts(_ attempts: [PageAttempt]) throws(SuggestionStoreError) {
        do {
            let ordered = attempts.sorted { ($0.source, $0.itemID) < ($1.source, $1.itemID) }
            let data = try ContractCoding.encoder.encode(
                PageAttemptsFile(schemaVersion: PageAttemptsFile.currentSchemaVersion, attempts: ordered))
            try (data + Data("\n".utf8)).write(to: pageAttemptsFile, options: .atomic)
        } catch {
            throw .unwritable(path: pageAttemptsFile.path, reason: error.localizedDescription)
        }
    }

    /// One bulk read of pages at a time, whatever its source, held until released or the process ends; `nil` when
    /// another holds it.
    public func holdPageReading() throws(SuggestionStoreError) -> SuggestionPassHold? {
        let file = root.appending(path: ".page-sizes.lock")
        let descriptor = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: file.path, reason: "could not open the lock") }
        guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(descriptor)
            return nil
        }
        return SuggestionPassHold(descriptor: descriptor)
    }
}
