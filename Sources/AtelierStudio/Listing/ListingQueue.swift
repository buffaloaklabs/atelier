import AtelierCore
import Foundation

/// What Send to Drawing Room's popup says after a send (the spec's two sentences).
public struct QueueReceipt: Sendable, Equatable {
    /// The file written in the inbox.
    public var file: URL
    /// `nil` when the page is a refusal or shows no product (the same test `ListingJob.read` makes).
    public var productName: String?
    /// The popup's sentence, verbatim from the spec.
    public var message: String

    public init(file: URL, productName: String?) {
        self.file = file
        self.productName = productName
        self.message =
            productName.map { "Sent: \($0) to Drawing Room" } ?? "No product found on this page; sent it anyway"
    }
}

/// Why a page was not queued.
public enum ListingQueueError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The JSON is not a `ProductPage`; the reason is for the log, and the sentence shown leaves it out (decision 803).
    case notAPage(String)
    /// The page's address is not `http` or `https`.
    case notAWebPage
    case tooLarge(bytes: Int)
    case newerVersion(Int)
    case writeFailed(String)

    public var description: String {
        switch self {
        case .notAPage: "The page's reading is not one Drawing Room understands."
        case .notAWebPage: "Drawing Room keeps only web pages, whose addresses start http:// or https://."
        case .tooLarge(let bytes):
            "The page is too large to keep: \(ListingQueue.kilobytes(Int64(bytes))), over the limit of "
                + "\(ListingQueue.kilobytes(QueuedProductPage.maximumBytes))."
        case .newerVersion(let version): "It was written by a newer Drawing Room (version \(version))."
        case .writeFailed(let reason): "It could not be written: \(reason)"
        }
    }
}

/// Send to Drawing Room's queue (decision 501). The Safari extension writes each page it captures to the inbox,
/// `listing-queue/` in the app group's container (`send`); Drawing Room moves each file from there into
/// `catalog/queue/` in its data directory, lists the waiting products and removes them. Only `LiveListingInbox` in
/// `AtelierStudioModels` and the extension's handler find the live inbox; tests pass temporary folders.
public struct ListingQueue: Sendable {
    public static let inboxFolderName = "listing-queue"
    public static let queueFolderName = "queue"
    public static let unreadableFolderName = "unreadable"

    /// The app group container's `listing-queue/`; `nil` when there is none (tests, screenshots).
    public let inbox: URL?
    /// `catalog/queue/`.
    public let queue: URL

    public init(inbox: URL?, queue: URL) {
        self.inbox = inbox
        self.queue = queue
    }

    /// `catalog/queue/` for a catalog folder.
    public static func queueURL(catalog: URL) -> URL {
        catalog.appending(path: queueFolderName)
    }

    // MARK: Sending

    /// The extension's half: decodes `pageJSON` (what `ExtractProductPage.js` returned), wraps it, and writes
    /// `<inbox>/<id>.json` through `.<id>.json.tmp` and a rename, creating the inbox when it is missing. The cap is
    /// checked on the file as written, the size `read` checks, so a page sent is never refused when it is collected;
    /// the reading is refused before decoding only past twice the cap (decision 514).
    public static func send(pageJSON: Data, to inbox: URL, now: Date) throws(ListingQueueError) -> QueueReceipt {
        guard Int64(pageJSON.count) <= 2 * QueuedProductPage.maximumBytes else {
            throw .tooLarge(bytes: pageJSON.count)
        }
        let decoded: ProductPage
        do {
            decoded = try ProductPage.decoded(from: pageJSON)
        } catch {
            throw .notAPage(String(describing: error))
        }
        let queued = QueuedProductPage(sentAt: now, page: decoded.capped)
        guard queued.pageURL != nil else { throw .notAWebPage }
        let data = try encode(queued)
        try ensureFolder(inbox)
        let file = inbox.appending(path: queued.fileName)
        try write(data, to: file)
        return QueueReceipt(file: file, productName: queued.productName)
    }

    // MARK: Collecting

    /// What one collection did.
    public struct Collection: Sendable, Equatable {
        /// The waiting products newly copied into `queue/`.
        public var moved: [UUID]
        /// One sentence per file that could not be read, moved to `queue/unreadable/`.
        public var problems: [String]
        /// What the sidebar shows of each product moved, worked out while it was read (decision 509).
        public var collected: [WaitingListing]

        public init(moved: [UUID] = [], problems: [String] = [], collected: [WaitingListing] = []) {
            self.moved = moved
            self.problems = problems
            self.collected = collected
        }
    }

    /// The reading `collect` and `WaitingListingStore` use: `ListingQueue.read`, or a test's.
    typealias Reader = @Sendable (URL) -> Result<QueuedProductPage, Unreadable>

    /// Moves every `<name>.json` in the inbox (dot files, the extension's writes in progress, skipped) into `queue/`; a
    /// no-op with no inbox. A file that reads is copied to `queue/<id>.json` through a temporary file and a rename,
    /// then deleted from the inbox, never renamed across folders, since the data directory may be on another volume;
    /// one already in `queue/` is only deleted from the inbox. A file that does not read is moved to
    /// `queue/unreadable/` with a sentence saying why, and never stops the rest (decision 501); so is a link or a folder
    /// named `*.json` (decision 510).
    public func collect() -> Collection {
        collect(read: { ListingQueue.read($0) })
    }

    func collect(read: Reader) -> Collection {
        guard let inbox, PieceCatalog.FileKind.of(inbox) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: inbox.path)
        else { return Collection() }
        let candidates = names.sorted().filter { !$0.hasPrefix(".") && $0.hasSuffix(".json") }
        guard !candidates.isEmpty else { return Collection() }
        do throws(ListingQueueError) {
            try ListingQueue.ensureFolder(queue)
        } catch {
            return Collection(problems: ["catalog/queue/ could not be used: \(error.description)"])
        }
        var collection = Collection()
        for name in candidates {
            let file = inbox.appending(path: name)
            switch read(file) {
            case .success(let queued):
                let destination = queue.appending(path: queued.fileName)
                if PieceCatalog.FileKind.of(destination) == .missing {
                    do throws(ListingQueueError) {
                        try ListingQueue.write(try ListingQueue.encode(queued), to: destination)
                    } catch {
                        collection.problems.append(
                            "\(ListingQueue.inboxFolderName)/\(name) was left in place: \(error.description)")
                        continue
                    }
                    collection.moved.append(queued.id)
                    if let url = queued.pageURL {
                        collection.collected.append(WaitingListing(queued, pageURL: url, file: destination))
                    }
                }
                try? FileManager.default.removeItem(at: file)
            case .failure(let problem):
                // Gone since it was listed, collected by another Drawing Room: nothing to say.
                guard PieceCatalog.FileKind.of(file) != .missing else { continue }
                collection.problems.append(
                    setAside(file, from: ListingQueue.inboxFolderName + "/", because: problem.reason))
            }
        }
        return collection
    }

    /// Every waiting product in `queue/`, newest `sentAt` first, and a sentence for each file that does not read.
    public func items() -> (items: [QueuedProductPage], problems: [String]) {
        guard PieceCatalog.FileKind.of(queue) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: queue.path)
        else { return ([], []) }
        var items: [QueuedProductPage] = []
        var problems: [String] = []
        for name in names.sorted() where !name.hasPrefix(".") && name.hasSuffix(".json") {
            switch ListingQueue.read(queue.appending(path: name)) {
            case .success(let queued): items.append(queued)
            case .failure(let problem): problems.append("catalog/queue/\(name) could not be read: \(problem.reason)")
            }
        }
        items.sort { $0.sentAt != $1.sentAt ? $0.sentAt > $1.sentAt : $0.id.uuidString < $1.id.uuidString }
        return (items, problems)
    }

    /// Deletes `queue/<id>.json`; a missing file is not an error.
    public func remove(id: UUID) throws(ListingQueueError) {
        let file = queue.appending(path: QueuedProductPage.fileName(for: id))
        switch PieceCatalog.FileKind.of(file) {
        case .missing: return
        case .regular:
            do {
                try FileManager.default.removeItem(at: file)
            } catch {
                throw .writeFailed("\(file.lastPathComponent) could not be removed: \(error.localizedDescription)")
            }
        case .directory, .other: throw .writeFailed("\(file.lastPathComponent) is not a regular file")
        }
    }

    /// A queue file read and checked: at most `maximumBytes`, a version this build reads, a web page's address. A read
    /// that fails is tried once more before the file is called unreadable (decision 510).
    static func read(_ file: URL, load: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> Result<
        QueuedProductPage, Unreadable
    > {
        switch PieceCatalog.FileKind.of(file) {
        case .regular: break
        case .directory: return .failure(Unreadable(reason: "it is a folder, not a file"))
        case .missing, .other: return .failure(Unreadable(reason: "it is not a regular file"))
        }
        let tooLarge = "it is larger than \(kilobytes(QueuedProductPage.maximumBytes))"
        if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64,
            size > QueuedProductPage.maximumBytes
        {
            return .failure(Unreadable(reason: tooLarge))
        }
        let data: Data
        do {
            data = try load(file)
        } catch {
            do {
                data = try load(file)
            } catch {
                return .failure(Unreadable(reason: error.localizedDescription))
            }
        }
        guard data.count <= QueuedProductPage.maximumBytes else { return .failure(Unreadable(reason: tooLarge)) }
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion,
            version > QueuedProductPage.currentSchemaVersion
        {
            return .failure(Unreadable(reason: ListingQueueError.newerVersion(version).description))
        }
        var queued: QueuedProductPage
        do {
            queued = try ContractCoding.decoder.decode(QueuedProductPage.self, from: data)
        } catch {
            return .failure(Unreadable(reason: "it is not a waiting product's file: \(error)"))
        }
        guard queued.pageURL != nil else {
            return .failure(Unreadable(reason: ListingQueueError.notAWebPage.description))
        }
        queued.page = queued.page.capped
        return .success(queued)
    }

    /// Moves `file` (a link or a folder as it is) to `queue/unreadable/`, numbered on a clash, and says so in one
    /// sentence that names it under `folder`.
    func setAside(_ file: URL, from folder: String, because reason: String) -> String {
        let name = file.lastPathComponent
        let unreadable = queue.appending(path: ListingQueue.unreadableFolderName)
        do {
            try ListingQueue.ensureFolder(unreadable)
            let stem = file.deletingPathExtension().lastPathComponent
            var destination = unreadable.appending(path: name)
            var number = 2
            while PieceCatalog.FileKind.of(destination) != .missing {
                destination = unreadable.appending(path: "\(stem)-\(number).\(file.pathExtension)")
                number += 1
            }
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            return "\(folder)\(name) could not be read, and was left in place: \(reason)"
        }
        return "\(folder)\(name) could not be read and was moved to catalog/queue/unreadable/: \(reason)"
    }

    /// The files set aside in `queue/unreadable/`, by name.
    public func unreadableFiles() -> [String] {
        let folder = queue.appending(path: ListingQueue.unreadableFolderName)
        guard PieceCatalog.FileKind.of(folder) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return [] }
        return names.filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Deletes every file set aside in `queue/unreadable/` (decision 510).
    public func removeUnreadableFiles() throws(ListingQueueError) {
        let folder = queue.appending(path: ListingQueue.unreadableFolderName)
        for name in unreadableFiles() {
            do {
                try FileManager.default.removeItem(at: folder.appending(path: name))
            } catch {
                throw .writeFailed("\(name) could not be removed: \(error.localizedDescription)")
            }
        }
    }

    /// A size as a person reads it, in whole kilobytes of 1,024 bytes.
    static func kilobytes(_ bytes: Int64) -> String {
        "\((bytes / 1024).formatted(.number.locale(Locale(identifier: "en_US")))) KB"
    }

    /// Why a queue file does not read, in words.
    struct Unreadable: Error {
        var reason: String
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }

    // MARK: Files

    static func encode(_ queued: QueuedProductPage) throws(ListingQueueError) -> Data {
        let data: Data
        do {
            data = try ContractCoding.encoder.encode(queued)
        } catch {
            throw .notAPage(String(describing: error))
        }
        guard data.count <= QueuedProductPage.maximumBytes else { throw .tooLarge(bytes: data.count) }
        return data
    }

    /// Writes `data` to `.<name>.tmp` beside `file`, flushes it and renames it to `file`.
    static func write(_ data: Data, to file: URL) throws(ListingQueueError) {
        let temporary = file.deletingLastPathComponent().appending(path: ".\(file.lastPathComponent).tmp")
        do {
            guard FileManager.default.createFile(atPath: temporary.path, contents: nil) else {
                throw ListingQueueError.writeFailed("\(temporary.lastPathComponent) could not be created")
            }
            let handle = try FileHandle(forWritingTo: temporary)
            defer { try? handle.close() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .writeFailed((error as? ListingQueueError)?.description ?? error.localizedDescription)
        }
        guard rename(temporary.path, file.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw .writeFailed("\(file.lastPathComponent) could not be put in place: \(reason)")
        }
    }

    /// Creates `folder` when it is missing; refuses one that is a link or a file.
    static func ensureFolder(_ folder: URL) throws(ListingQueueError) {
        switch PieceCatalog.FileKind.of(folder) {
        case .directory: return
        case .missing:
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw .writeFailed("\(folder.lastPathComponent)/ could not be created: \(error.localizedDescription)")
            }
        case .regular, .other: throw .writeFailed("\(folder.lastPathComponent)/ is not a real folder")
        }
    }
}

extension ProductPage {
    /// The page rebuilt through `init`, so its text is cut to the limits a decoded page skips.
    public var capped: ProductPage {
        ProductPage(
            finalURL: finalURL, canonicalURL: canonicalURL, title: title, jsonLD: jsonLD, microdata: microdata,
            arLinks: arLinks, modelViewers: modelViewers, images: images, openGraphImages: openGraphImages,
            visibleText: visibleText, detailsText: detailsText, selectedControls: selectedControls,
            titleBlockText: titleBlockText, loadedModels: loadedModels, viewerControl: viewerControl,
            siteName: siteName, metaDescription: metaDescription, cylindoViewers: cylindoViewers,
            viewerPage: viewerPage)
    }
}
