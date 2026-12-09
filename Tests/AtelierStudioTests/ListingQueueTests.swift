import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Send to Drawing Room's queue over temporary folders: the extension's write to the inbox, and the app's collection
/// into `catalog/queue/` (decision 501). No test names the live app group (`SafariExtensionGuardTests`).
struct ListingQueueTests {
    static let fixedDate = Date(timeIntervalSince1970: 1_796_000_000)
    static let queueFixtures = fixtureCatalog.root.appending(path: "listings/queue")

    /// A made-up page's JSON, as the reading script returns it, its address replaced when given.
    static func pageJSON(_ name: String, finalURL: String? = nil) throws -> Data {
        let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
        var page = try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
        if let finalURL { page.finalURL = finalURL }
        return try JSONEncoder().encode(page)
    }

    /// The made-up queue files, in name order.
    static func fixtureQueueFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: queueFixtures, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// A queue over two fresh temporary folders, and its inbox.
    static func temporaryQueue() throws -> (ListingQueue, URL) {
        let root = try temporaryDirectory()
        let inbox = root.appending(path: "inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        return (
            ListingQueue(inbox: inbox, queue: ListingQueue.queueURL(catalog: root.appending(path: "catalog"))), inbox
        )
    }

    static func copyFixtures(to inbox: URL) throws {
        for file in try fixtureQueueFiles() {
            try FileManager.default.copyItem(at: file, to: inbox.appending(path: file.lastPathComponent))
        }
    }

    // MARK: Sending

    @Test func sendWritesOneFileThroughARename() throws {
        let inbox = try temporaryDirectory()
        let receipt = try ListingQueue.send(
            pageJSON: try Self.pageJSON("jsonld-product-3dmodel"), to: inbox, now: Self.fixedDate)
        let names = try FileManager.default.contentsOfDirectory(atPath: inbox.path)
        #expect(names == [receipt.file.lastPathComponent])
        #expect(receipt.file.pathExtension == "json")
        let queued = try ContractCoding.decoder.decode(QueuedProductPage.self, from: Data(contentsOf: receipt.file))
        #expect(queued.schemaVersion == 1 && queued.sentAt == Self.fixedDate)
        #expect(receipt.file.lastPathComponent == "\(queued.id.uuidString.lowercased()).json")
        let name = try #require(receipt.productName)
        #expect(receipt.message == "Sent: \(name) to Drawing Room")
        #expect(name == ListingParser.parse(queued.page).name)
    }

    @Test func aRefusalIsSentWithTheNoProductSentence() throws {
        let receipt = try ListingQueue.send(
            pageJSON: try Self.pageJSON("refusal-page", finalURL: "https://shop.example.com/p/1"),
            to: try temporaryDirectory(), now: Self.fixedDate)
        #expect(receipt.productName == nil)
        #expect(receipt.message == "No product found on this page; sent it anyway")
    }

    @Test func sendRefusesWhatIsNotAWebPage() throws {
        let inbox = try temporaryDirectory()
        #expect(throws: ListingQueueError.notAWebPage) {
            try ListingQueue.send(
                pageJSON: try Self.pageJSON("ar-links", finalURL: "file:///tmp/x.html"), to: inbox, now: Self.fixedDate)
        }
        #expect(throws: ListingQueueError.self) {
            try ListingQueue.send(pageJSON: Data("{}".utf8), to: inbox, now: Self.fixedDate)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
    }

    @Test func sendRefusesAPageOverTheCap() throws {
        let inbox = try temporaryDirectory()
        // `ProductPage.init` cuts the visible text, so the bulk is in JSON-LD blocks: 60 of 150 KiB, 9 MiB in all.
        let block = String(repeating: "x", count: 150 * 1024)
        let page = ProductPage(finalURL: "https://shop.example.com/p/big", jsonLD: Array(repeating: block, count: 60))
        let json = try JSONEncoder().encode(page)
        #expect {
            try ListingQueue.send(pageJSON: json, to: inbox, now: Self.fixedDate)
        } throws: { error in
            if case .tooLarge = error as? ListingQueueError { return true }
            return false
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
    }

    @Test func theMadeUpQueueFixturesRead() throws {
        let files = try Self.fixtureQueueFiles()
        #expect(files.count == 3)
        for file in files {
            let queued = try ContractCoding.decoder.decode(QueuedProductPage.self, from: Data(contentsOf: file))
            #expect(queued.pageURL?.host()?.hasSuffix("example.com") == true, "\(file.lastPathComponent)")
            #expect(file.lastPathComponent == queued.fileName)
        }
    }
}
