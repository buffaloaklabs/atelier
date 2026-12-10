import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `WaitingListingStore` over temporary folders holding the made-up queued pages: summaries kept per file, one waiting
/// product per page address, and each problem reported once while it lasts (decisions 509, 510 and 512).
struct WaitingListingStoreTests {
    /// How many files the store read.
    final class Count: Sendable {
        let value = Mutex(0)
    }

    static func store(_ queue: ListingQueue, counting count: Count) -> WaitingListingStore {
        WaitingListingStore(queue: queue) { file in
            count.value.withLock { $0 += 1 }
            return ListingQueue.read(file)
        }
    }

    @Test func aSummaryIsReadOncePerFile() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        try ListingQueueTests.copyFixtures(to: inbox)
        let count = Count()
        let store = Self.store(queue, counting: count)
        let first = await store.refresh()
        #expect(
            first.items.map(\.name) == ["Made-Up Harbor Sofa (72\"–90\")", "Made-Up Lounge Chair", "shop.example.com"])
        #expect(first.items.map(\.site) == Array(repeating: "shop.example.com", count: 3))
        #expect(count.value.withLock { $0 } == 3)
        let second = await store.refresh()
        #expect(second == WaitingListingStore.Snapshot(items: first.items))
        #expect(count.value.withLock { $0 } == 3)
    }

    /// A newer send of the same address replaces the older one, whichever is collected first (decision 512).
    @Test func aNewerSendOfAPageReplacesTheOlder() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        let json = try ListingQueueTests.pageJSON(
            "jsonld-product-3dmodel", finalURL: "https://shop.example.com/p/made-up-lounge-chair/?color=oak#reviews")
        let older = try ListingQueue.send(pageJSON: json, to: inbox, now: ListingQueueTests.fixedDate)
        let store = WaitingListingStore(queue: queue)
        let first = await store.refresh()
        #expect(first.items.count == 1)
        let newer = try ListingQueue.send(
            pageJSON: try ListingQueueTests.pageJSON(
                "jsonld-product-3dmodel", finalURL: "https://shop.example.com/p/made-up-lounge-chair/?color=oak"),
            to: inbox, now: ListingQueueTests.fixedDate.addingTimeInterval(60))
        let second = await store.refresh()
        #expect(second.items.map(\.file.lastPathComponent) == [newer.file.lastPathComponent])
        #expect(!FileManager.default.fileExists(atPath: queue.queue.appending(path: older.file.lastPathComponent).path))
        // Another color is another address, and waits beside it.
        _ = try ListingQueue.send(
            pageJSON: try ListingQueueTests.pageJSON(
                "jsonld-product-3dmodel", finalURL: "https://shop.example.com/p/made-up-lounge-chair/?color=ash"),
            to: inbox, now: ListingQueueTests.fixedDate)
        #expect(await store.refresh().items.count == 2)
    }

    /// An older send collected after a newer one of the same address is dropped.
    @Test func anOlderSendCollectedLaterIsDropped() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        let json = try ListingQueueTests.pageJSON("jsonld-product-3dmodel")
        let newer = try ListingQueue.send(pageJSON: json, to: inbox, now: ListingQueueTests.fixedDate)
        let store = WaitingListingStore(queue: queue)
        _ = await store.refresh()
        _ = try ListingQueue.send(pageJSON: json, to: inbox, now: ListingQueueTests.fixedDate.addingTimeInterval(-60))
        let listed = await store.refresh()
        #expect(listed.items.map(\.file.lastPathComponent) == [newer.file.lastPathComponent])
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: queue.queue.path).filter { $0.hasSuffix(".json") }.count
                == 1)
    }

    /// A queue file that stops reading is set aside and noticed once; the unreadable files can be removed (decision
    /// 510).
    @Test func aQueueFileThatDoesNotReadIsSetAsideOnce() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        try ListingQueueTests.copyFixtures(to: inbox)
        let store = WaitingListingStore(queue: queue)
        _ = await store.refresh()
        try Data("{".utf8).write(to: queue.queue.appending(path: "damaged.json"))
        let found = await store.refresh()
        #expect(found.items.count == 3)
        #expect(found.unreadableCount == 1)
        #expect(found.newProblems.count == 1)
        #expect(
            found.newProblems.first?.hasPrefix("catalog/queue/damaged.json could not be read and was moved") == true)
        let again = await store.refresh()
        #expect(again.newProblems.isEmpty && again.unreadableCount == 1)
        let (cleared, failure) = await store.removeUnreadableFiles()
        #expect(failure == nil && cleared.unreadableCount == 0)
    }

    /// A problem that lasts, such as a queue folder that cannot be used, is reported once until it changes.
    @Test func aLastingProblemIsReportedOnce() async throws {
        let root = try temporaryDirectory()
        let inbox = root.appending(path: "inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let catalog = root.appending(path: "catalog")
        try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
        try Data().write(to: catalog.appending(path: "queue"))
        try ListingQueueTests.copyFixtures(to: inbox)
        let store = WaitingListingStore(
            queue: ListingQueue(inbox: inbox, queue: ListingQueue.queueURL(catalog: catalog)))
        #expect(await store.refresh().newProblems.count == 1)
        #expect(await store.refresh().newProblems.isEmpty)
        #expect(await store.refresh().newProblems.isEmpty)
        // Once it is fixed, the products are collected and nothing more is said.
        try FileManager.default.removeItem(at: catalog.appending(path: "queue"))
        let fixed = await store.refresh()
        #expect(fixed.newProblems.isEmpty && fixed.items.count == 3)
    }

    /// A queue file deleted by another Drawing Room between the listing and the read is skipped without a word.
    @Test func aFileGoneMidRefreshIsSkippedSilently() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        try ListingQueueTests.copyFixtures(to: inbox)
        _ = queue.collect()
        let gone = queue.queue.appending(path: "22222222-2222-4222-8222-222222222222.json")
        let store = WaitingListingStore(queue: queue) { file in
            if file == gone { try? FileManager.default.removeItem(at: file) }
            return ListingQueue.read(file)
        }
        let listed = await store.refresh()
        #expect(listed.items.count == 2)
        #expect(listed.newProblems.isEmpty && listed.unreadableCount == 0)
    }

    @Test func pageReadsTheWaitingFile() async throws {
        let (queue, inbox) = try ListingQueueTests.temporaryQueue()
        try ListingQueueTests.copyFixtures(to: inbox)
        let store = WaitingListingStore(queue: queue)
        let listed = await store.refresh()
        let chair = try #require(listed.items.first { $0.name == "Made-Up Lounge Chair" })
        let page = try await store.page(chair.id)
        #expect(page.finalURL == chair.pageURL.absoluteString)
        await #expect(throws: PageLoadError.self) { try await store.page(UUID()) }
    }
}
