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

    // MARK: Collecting

    @Test func collectMovesEachSnapshotIntoTheQueue() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        try Self.copyFixtures(to: inbox)
        let collection = queue.collect()
        #expect(collection.moved.count == 3 && collection.problems.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
        let listed = queue.items()
        #expect(listed.problems.isEmpty)
        // Newest first: the product group, the chair with its 3D model, then the refusal.
        #expect(
            listed.items.map(\.id.uuidString) == [
                "22222222-2222-4222-8222-222222222222", "11111111-1111-4111-8111-111111111111",
                "33333333-3333-4333-8333-333333333333",
            ])
        let hidden = try FileManager.default.contentsOfDirectory(atPath: queue.queue.path).filter { $0.hasPrefix(".") }
        #expect(hidden.isEmpty)
    }

    /// Nothing expires: a product sent 50 days ago is still waiting.
    @Test func anOldSnapshotIsKept() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        try Self.copyFixtures(to: inbox)
        _ = queue.collect()
        let old = try #require(queue.items().items.first { $0.id.uuidString.hasPrefix("33333333") })
        #expect(old.sentAt < Self.fixedDate.addingTimeInterval(-30 * 86_400))
    }

    @Test func temporaryFilesAreLeftAlone() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        let temporary = inbox.appending(path: ".abc.json.tmp")
        try Data("{".utf8).write(to: temporary)
        let hiddenJSON = inbox.appending(path: ".abc.json")
        try Data("{".utf8).write(to: hiddenJSON)
        #expect(queue.collect() == ListingQueue.Collection())
        #expect(FileManager.default.fileExists(atPath: temporary.path))
        #expect(FileManager.default.fileExists(atPath: hiddenJSON.path))
    }

    @Test func anUnreadableFileIsSetAsideAndTheRestCollected() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        let good = try #require(try Self.fixtureQueueFiles().first)
        try FileManager.default.copyItem(at: good, to: inbox.appending(path: good.lastPathComponent))
        try Data("{".utf8).write(to: inbox.appending(path: "bad.json"))
        let text = try String(contentsOf: good, encoding: .utf8)
        try text.replacingOccurrences(of: "\"schemaVersion\": 1", with: "\"schemaVersion\": 2")
            .write(to: inbox.appending(path: "newer.json"), atomically: true, encoding: .utf8)
        try text.replacingOccurrences(of: "https://shop.example.com/", with: "file:///tmp/")
            .write(to: inbox.appending(path: "file.json"), atomically: true, encoding: .utf8)
        try Data(repeating: 0x20, count: 9 * 1_048_576).write(to: inbox.appending(path: "big.json"))
        let collection = queue.collect()
        #expect(collection.moved.map { $0.uuidString.lowercased() } == [good.deletingPathExtension().lastPathComponent])
        #expect(collection.problems.count == 4)
        #expect(collection.problems.allSatisfy { $0.contains("was moved to catalog/queue/unreadable/") })
        #expect(collection.problems.contains { $0.contains("newer.json") && $0.contains("newer Drawing Room") })
        let unreadable = queue.queue.appending(path: "unreadable")
        #expect(
            try Set(FileManager.default.contentsOfDirectory(atPath: unreadable.path))
                == ["bad.json", "newer.json", "file.json", "big.json"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
        #expect(queue.items().items.count == 1)
        // A second bad file with a name already set aside is numbered.
        try Data("{".utf8).write(to: inbox.appending(path: "bad.json"))
        _ = queue.collect()
        #expect(FileManager.default.fileExists(atPath: unreadable.appending(path: "bad-2.json").path))
    }

    /// After a crash between the copy and the inbox delete, or with two Drawing Rooms open: one waiting product.
    @Test func collectingTwiceKeepsOneCopy() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        let file = try #require(try Self.fixtureQueueFiles().first)
        try FileManager.default.copyItem(at: file, to: inbox.appending(path: file.lastPathComponent))
        #expect(queue.collect().moved.count == 1)
        try FileManager.default.copyItem(at: file, to: inbox.appending(path: file.lastPathComponent))
        let again = queue.collect()
        #expect(again.moved.isEmpty && again.problems.isEmpty)
        #expect(queue.items().items.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).isEmpty)
    }

    @Test func removeDeletesOneWaitingProduct() throws {
        let (queue, inbox) = try Self.temporaryQueue()
        try Self.copyFixtures(to: inbox)
        _ = queue.collect()
        let id = try #require(queue.items().items.first?.id)
        try queue.remove(id: id)
        #expect(queue.items().items.count == 2)
        #expect(!queue.items().items.contains { $0.id == id })
        try queue.remove(id: id)
    }

    @Test func noInboxCollectsNothing() throws {
        let root = try temporaryDirectory()
        let queue = ListingQueue(inbox: nil, queue: ListingQueue.queueURL(catalog: root.appending(path: "catalog")))
        #expect(queue.collect() == ListingQueue.Collection(moved: [], problems: []))
        #expect(queue.items().items.isEmpty)
    }

    /// A link in the queue folder's place is refused, and the inbox is left as it was.
    @Test func aLinkInTheQueuesPlaceIsRefused() throws {
        let root = try temporaryDirectory()
        let inbox = root.appending(path: "inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let catalog = root.appending(path: "catalog")
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        let elsewhere = try temporaryDirectory()
        try FileManager.default.createSymbolicLink(at: catalog.appending(path: "queue"), withDestinationURL: elsewhere)
        try Self.copyFixtures(to: inbox)
        let collection = ListingQueue(inbox: inbox, queue: ListingQueue.queueURL(catalog: catalog)).collect()
        #expect(collection.moved.isEmpty && collection.problems.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.path).count == 3)
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).isEmpty)
    }

    // MARK: The age text

    private static func queued(sentAt text: String) throws -> QueuedProductPage {
        let date = try #require(ISO8601DateFormatter().date(from: text))
        return QueuedProductPage(sentAt: date, page: ProductPage(finalURL: "https://shop.example.com/p/1"))
    }

    @Test func sentTextCountsCalendarDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-09T18:00:00Z"))
        #expect(try Self.queued(sentAt: "2026-12-09T16:30:00Z").sentText(now: now, calendar: calendar) == "Sent today")
        #expect(
            try Self.queued(sentAt: "2026-12-08T17:00:00Z").sentText(now: now, calendar: calendar) == "Sent yesterday")
        #expect(
            try Self.queued(sentAt: "2026-10-20T15:00:00Z").sentText(now: now, calendar: calendar)
                == "Sent 50 days ago")
        // The day turns at midnight in the calendar's time zone, not after 24 hours.
        #expect(
            try Self.queued(sentAt: "2026-12-09T07:30:00Z").sentText(now: now, calendar: calendar) == "Sent yesterday")
    }
}
