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
    /// The JSON is not a `ProductPage`.
    case notAPage(String)
    /// The page's address is not `http` or `https`.
    case notAWebPage
    case tooLarge(bytes: Int)
    case newerVersion(Int)
    case writeFailed(String)

    public var description: String {
        switch self {
        case .notAPage(let reason): "The page's reading is not one Drawing Room understands: \(reason)"
        case .notAWebPage: "Drawing Room keeps only web pages, whose addresses start http:// or https://."
        case .tooLarge(let bytes):
            "The page is too large to keep: \(bytes / 1_048_576) MiB, over the limit of "
                + "\(QueuedProductPage.maximumBytes / 1_048_576) MiB."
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
    /// `<inbox>/<id>.json` through `.<id>.json.tmp` and a rename, creating the inbox when it is missing.
    public static func send(pageJSON: Data, to inbox: URL, now: Date) throws(ListingQueueError) -> QueueReceipt {
        guard pageJSON.count <= QueuedProductPage.maximumBytes else { throw .tooLarge(bytes: pageJSON.count) }
        let decoded: ProductPage
        do {
            decoded = try JSONDecoder().decode(ProductPage.self, from: pageJSON)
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
    var capped: ProductPage {
        ProductPage(
            finalURL: finalURL, canonicalURL: canonicalURL, title: title, jsonLD: jsonLD, microdata: microdata,
            arLinks: arLinks, modelViewers: modelViewers, images: images, openGraphImages: openGraphImages,
            visibleText: visibleText, detailsText: detailsText)
    }
}
