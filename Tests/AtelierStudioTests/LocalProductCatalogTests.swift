import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `LocalProductCatalog`: entries under `ATELIER_DATA_DIR/catalog/`, found by any identifier (decision 430).
struct LocalProductCatalogTests {
    static let date = Date(timeIntervalSince1970: 1_796_000_000)

    private func fakeModel(in folder: URL, named name: String = "model.usdz") throws -> URL {
        let url = folder.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private func draft(_ identifiers: [ProductIdentifier], price: Decimal? = 1899) -> CatalogEntryDraft {
        CatalogEntryDraft(
            identifiers: identifiers, name: "Made-Up Lounge Chair", maker: "Harbor & Pine",
            dimensions: ItemSize(width: 0.84, depth: 0.97, height: 0.82),
            price: price.map {
                PriceSighting(
                    price: Money(amount: $0, currency: "USD"), seenAt: LocalProductCatalogTests.date,
                    pageURL: "https://shop.example.com/p/made-up-lounge-chair")
            },
            productURL: "https://shop.example.com/p/made-up-lounge-chair",
            photoURLs: ["https://images.example.com/chair-1.jpg"],
            provenance: .pageModel(url: "https://models.example.com/chair.usdz"))
    }

    private let gtin = ProductIdentifier.gtin("4006381333931")!
    private let url = ProductIdentifier.canonicalURL("https://shop.example.com/p/made-up-lounge-chair")!

    @Test func addedEntryIsFoundByAnyIdentifier() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"), now: { LocalProductCatalogTests.date })
        let photo = root.appending(path: "chair.JPG")
        try Data("made-up photo".utf8).write(to: photo)
        let entry = try catalog.add(
            draft([url, gtin]), workingModel: try fakeModel(in: root),
            fullModel: try fakeModel(in: root, named: "f.usdz"),
            photos: [photo])
        #expect(entry.identifiers == [gtin.key, url.key])
        #expect(entry.photoFiles == ["photos/1.jpg"])
        #expect(try catalog.entry(matching: [url])?.id == entry.id)
        #expect(try catalog.entry(matching: [gtin])?.id == entry.id)
        #expect(try catalog.entry(matching: [.retailerID(retailer: "amazon", id: "B0TESTASIN")]) == nil)
        #expect(catalog.modelURL(for: entry) != nil)
        #expect(catalog.fullModelURL(for: entry) != nil)
        #expect(catalog.photoURLs(for: entry).count == 1)
        let hidden = try FileManager.default.contentsOfDirectory(atPath: catalog.url.path).filter { $0.hasPrefix(".") }
        #expect(hidden.isEmpty)
    }

    @Test func laterStrongerIdentifierIsMerged() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        #expect(try catalog.entry(matching: [gtin]) == nil)
        let recorded = try catalog.record(identifiers: [gtin, url], price: nil, in: entry.id)
        #expect(recorded.identifiers == [gtin.key, url.key])
        #expect(try catalog.entry(matching: [gtin])?.id == entry.id)
    }

    @Test func entryIDNeverChanges() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let recorded = try catalog.record(identifiers: [gtin], price: nil, in: entry.id)
        #expect(recorded.id == entry.id)
        #expect(try catalog.entries().map(\.id) == [entry.id])
    }

    @Test func samePriceIsNotRepeated() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let again = PriceSighting(
            price: Money(amount: 1899, currency: "USD"),
            seenAt: LocalProductCatalogTests.date.addingTimeInterval(86_400),
            pageURL: entry.productURL)
        #expect(try catalog.record(identifiers: [], price: again, in: entry.id).prices.count == 1)
    }

    @Test func newPriceIsAppended() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let lower = PriceSighting(
            price: Money(amount: 1599, currency: "USD"),
            seenAt: LocalProductCatalogTests.date.addingTimeInterval(86_400),
            pageURL: entry.productURL)
        let recorded = try catalog.record(identifiers: [], price: lower, in: entry.id)
        #expect(recorded.prices.map(\.price.amount) == [1899, 1599])
        #expect(recorded.latestPrice?.price.words == "$1,599.00")
    }

    @Test func brokenEntryIsSkippedAndReported() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let broken = catalog.url.appending(path: "broken-entry")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: broken.appending(path: "entry.json"))
        let scan = catalog.scan()
        #expect(scan.entries.map(\.id) == [entry.id])
        #expect(scan.problems.count == 1)
        #expect(scan.problems.first?.contains("broken-entry") == true)
        #expect(try catalog.entry(matching: [url])?.id == entry.id)
    }

    @Test func linkedEntryFolderIsRefused() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let elsewhere = root.appending(path: "elsewhere")
        try FileManager.default.moveItem(at: catalog.url.appending(path: entry.id), to: elsewhere)
        try FileManager.default.createSymbolicLink(
            at: catalog.url.appending(path: entry.id), withDestinationURL: elsewhere)
        let scan = catalog.scan()
        #expect(scan.entries.isEmpty)
        #expect(scan.problems.count == 1)
        #expect(throws: CatalogError.self) { try catalog.entry(id: entry.id) }
    }

    @Test func modelMustBeAUSDZ() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let text = root.appending(path: "model.usdz")
        try Data("not a model".utf8).write(to: text)
        #expect {
            try catalog.add(draft([url]), workingModel: text, fullModel: nil, photos: [])
        } throws: { error in
            guard case .notAModel = error as? CatalogError else { return false }
            return true
        }
        #expect(try catalog.entries().isEmpty)
    }

    @Test func pendingExpiresAfterSevenDays() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let pending = PendingGeneration(
            taskID: "made-up-task-1", service: "tripo", identifiers: [url], name: "Made-Up Lounge Chair",
            maker: "Harbor & Pine", productURL: "https://shop.example.com/p/made-up-lounge-chair",
            photoURL: "https://images.example.com/chair-1.jpg",
            estimate: Money(amount: Decimal(string: "0.3")!, currency: "USD"),
            ledgerReservationID: UUID(), submittedAt: LocalProductCatalogTests.date)
        try catalog.addPending(pending)
        let sixDays = LocalProductCatalogTests.date.addingTimeInterval(6 * 86_400)
        #expect(try catalog.pending(matching: [url], now: sixDays) == pending)
        #expect(try catalog.pending(matching: [gtin], now: sixDays) == nil)
        let eightDays = LocalProductCatalogTests.date.addingTimeInterval(8 * 86_400)
        #expect(try catalog.pending(matching: [url], now: eightDays) == nil)
        #expect(try catalog.pending(matching: [url], now: sixDays) == nil)
    }

    @Test func pendingIsRemoved() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let pending = PendingGeneration(
            taskID: "made-up-task-2", service: "tripo", identifiers: [url], name: "Made-Up Lounge Chair", maker: nil,
            productURL: "https://shop.example.com/p/made-up-lounge-chair", photoURL: "https://images.example.com/1.jpg",
            estimate: Money(amount: 1, currency: "USD"), ledgerReservationID: nil,
            submittedAt: LocalProductCatalogTests.date)
        try catalog.addPending(pending)
        try catalog.removePending(taskID: "made-up-task-2")
        #expect(try catalog.pending(matching: [url], now: LocalProductCatalogTests.date) == nil)
        #expect(throws: CatalogError.self) {
            var bad = pending
            bad.taskID = "../escape"
            try catalog.addPending(bad)
        }
    }

    @Test func setFrontKeepsTheTurnAndOutline() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let outline = [Vec2(x: -0.4, z: -0.4), Vec2(x: -0.4, z: 0.4), Vec2(x: 0.4, z: 0.4), Vec2(x: 0.4, z: -0.4)]
        let bounds = OutlineBounds(min: Vec2(x: -0.42, z: -0.42), max: Vec2(x: 0.42, z: 0.42))
        try catalog.setFront(turn: -90, outline: outline, bounds: bounds, of: entry.id)
        let read = try catalog.entry(id: entry.id)
        #expect(read.frontTurnDegrees == 270)
        #expect(read.planOutline == outline)
        #expect(read.outlineBounds == bounds)
    }
}
