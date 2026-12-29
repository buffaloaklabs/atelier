import AtelierCore
import Foundation
import Synchronization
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

    private let gtin = ProductIdentifier.gtin("2001234567893")!
    /// Another made-up GTIN, with a valid check digit: another size of the same chair.
    static let otherGTIN = "2009876543213"
    private let url = ProductIdentifier.canonicalURL("https://shop.example.com/p/made-up-lounge-chair")!

    @Test func addedEntryIsFoundByAStrongIdentifierOnly() throws {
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
        // A canonical URL alone never matches: one page may show several variants (decision 453).
        #expect(try catalog.entry(matching: [url]) == nil)
        #expect(try catalog.entry(fromSamePageAs: [url])?.id == entry.id)
        #expect(try catalog.entry(matching: [gtin])?.id == entry.id)
        #expect(try catalog.entry(matching: [.retailerID(retailer: "amazon", id: "B0TESTASIN")]) == nil)
        #expect(catalog.modelURL(for: entry) != nil)
        #expect(catalog.fullModelURL(for: entry) != nil)
        #expect(catalog.photoURLs(for: entry).count == 1)
        let hidden = try FileManager.default.contentsOfDirectory(atPath: catalog.url.path).filter { $0.hasPrefix(".") }
        #expect(hidden.isEmpty)
    }

    @Test func identifiersMergeOnlyIntoTheSameProduct() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(
            draft([gtin, url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let part = ProductIdentifier.makerPart(maker: "Harbor & Pine", mpn: "HP-100")!
        // The same GTIN: the maker's part number joins the entry.
        #expect(try catalog.record(identifiers: [gtin, part], price: nil, in: entry.id).identifiers.count == 3)
        #expect(try catalog.entry(matching: [part])?.id == entry.id)
        // Matched by a weaker key (the URL) alone: nothing merges (decision 453).
        let other = ProductIdentifier.gtin(Self.otherGTIN)!
        #expect(try catalog.record(identifiers: [other, url], price: nil, in: entry.id).identifiers.count == 3)
        #expect(try catalog.entry(matching: [other]) == nil)
    }

    @Test func variantsOfOnePageStaySeparate() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let other = ProductIdentifier.gtin(Self.otherGTIN)!
        let first = try catalog.add(
            draft([gtin, url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        // Another size on the same page, with its own GTIN: not this entry's product, nor from the same page as far
        // as matching goes, since the GTINs conflict.
        #expect(try catalog.entry(matching: [other, url]) == nil)
        #expect(try catalog.entry(fromSamePageAs: [other, url]) == nil)
        let second = try catalog.add(
            draft([other, url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        #expect(first.id != second.id)
        #expect(try catalog.entry(matching: [other])?.id == second.id)
        #expect(try catalog.entry(matching: [gtin])?.id == first.id)
        // Two URL-only variants: numbered apart.
        let plain = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let again = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        #expect(again.id == "\(plain.id)-2")
    }

    @Test func conflictingIdentifiersNeverMatch() {
        let other = ProductIdentifier.gtin(Self.otherGTIN)!
        let asin = ProductIdentifier.retailerID(retailer: "amazon", id: "B0MADEUP01")
        #expect(ProductIdentifier.sameProduct([gtin, asin], [asin]))
        #expect(!ProductIdentifier.sameProduct([gtin, asin], [other, asin]))
        #expect(!ProductIdentifier.sameProduct([url], [url]))
        #expect(ProductIdentifier.samePage([url], [url, gtin]))
        #expect(!ProductIdentifier.samePage([url, other], [url, gtin]))
    }

    @Test func entryIDNeverChanges() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let entry = try catalog.add(draft([url]), workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        let recorded = try catalog.record(identifiers: [], price: nil, in: entry.id)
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
        #expect(try catalog.entry(fromSamePageAs: [url])?.id == entry.id)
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

    /// Several generations begun at once in a catalog with no folder yet are each recorded, their photos kept: See the
    /// Room with These sends up to eight together, and one that found the folder just made by another was refused.
    @Test func recordsWrittenTogetherInANewCatalogAreAllKept() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (photo, digest) = try preparedImage(in: folder)
        for round in 0..<40 {
            let catalog = LocalProductCatalog(url: folder.appending(path: "catalog-\(round)"))
            let failures = Mutex<[String]>([])
            DispatchQueue.concurrentPerform(iterations: 8) { index in
                do {
                    try catalog.keepInput(photo, sha256: digest)
                    try catalog.addPending(pending("made-up-\(index)", input: digest))
                } catch {
                    failures.withLock { $0.append("\(error)") }
                }
            }
            #expect(failures.withLock { $0 } == [])
            #expect(catalog.pendingGenerations(now: .distantPast).count == 8)
        }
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

    /// A photo's edit is read back whole, is never taken for the product's model, and an earlier record without its
    /// fields, or one of a purpose this build does not know, does not stop the others being read (decision 1791).
    @Test func anEditsRecordStandsBesideOlderOnes() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let now = LocalProductCatalogTests.date
        var edit = PendingGeneration(
            taskID: "made-up-edit-1", service: "tripo", identifiers: [url], name: "Made-Up Lounge Chair", maker: nil,
            productURL: "https://shop.example.com/p/made-up-lounge-chair", photoURL: "https://images.example.com/1.jpg",
            estimate: Money(amount: 1, currency: "USD"), ledgerReservationID: nil, submittedAt: now)
        edit.purpose = .photoEdit
        edit.prompt = "Remove the books."
        edit.editModel = "seedream_v5"
        edit.photoSHA256 = String(repeating: "a", count: 64)
        try catalog.addPending(edit)
        #expect(try catalog.pending(matching: [url], now: now) == nil)

        var earlier = edit
        (earlier.taskID, earlier.purpose, earlier.prompt) = ("earlier", nil, nil)
        (earlier.editModel, earlier.photoSHA256) = (nil, nil)
        try catalog.addPending(earlier)
        let folder = root.appending(path: "catalog/pending")
        let written = try String(contentsOf: folder.appending(path: "earlier.json"), encoding: .utf8)
        for field in ["purpose", "editModel", "photoSHA256", "photoSourceURL"] {
            #expect(!written.contains("\"\(field)\""))
        }
        let unknown = try String(contentsOf: folder.appending(path: "made-up-edit-1.json"), encoding: .utf8)
            .replacingOccurrences(of: "photoEdit", with: "madeUpPurpose")
        try Data(unknown.utf8).write(to: folder.appending(path: "later.json"))
        let read = catalog.pendingGenerations(now: now)
        #expect(read.map(\.taskID) == ["earlier", "made-up-edit-1"])
        #expect(read.last == edit && read.last?.isUnfinishedEdit == true)
        #expect(read.first?.isGeneration == true && read.first?.photoSHA256 == nil)

        edit.photoSHA256 = "../escape"
        #expect(throws: CatalogError.self) { try catalog.addPending(edit) }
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

    /// `catalog/queue/` holds Send to Drawing Room's waiting products, never an entry (decision 501).
    @Test func theQueueFolderIsNotAnEntry() throws {
        let catalog = LocalProductCatalog(url: try temporaryDirectory())
        try FileManager.default.createDirectory(
            at: catalog.url.appending(path: "queue"), withIntermediateDirectories: true)
        let scan = catalog.scan()
        #expect(scan.entries.isEmpty && scan.problems.isEmpty)
    }

    /// `CatalogEntry.makeID` always ends in a hash, so no product makes `queue`; the reservation is checked directly.
    @Test func aNewEntryNeverTakesTheQueuesName() throws {
        let catalog = LocalProductCatalog(url: try temporaryDirectory())
        #expect(try catalog.freeID(for: "queue") == "queue-2")
        #expect(try catalog.freeID(for: "pending") == "pending-2")
        #expect(try catalog.freeID(for: "made-up-chair-0123456789") == "made-up-chair-0123456789")
    }

    // MARK: A generation's prepared photo (decision 1331)

    /// Made-up image bytes and their digest.
    private func preparedImage(in folder: URL, _ text: String = "made-up prepared image") throws -> (URL, String) {
        let file = folder.appending(path: "prepared-\(UUID().uuidString).png")
        let data = Data(text.utf8)
        try data.write(to: file)
        return (file, SHA256Digest.hex(of: data))
    }

    private func pending(_ taskID: String, input digest: String?) -> PendingGeneration {
        var record = PendingGeneration(
            taskID: taskID, service: "tripo", identifiers: [url], name: "Made-Up Lounge Chair", maker: nil,
            productURL: "https://shop.example.com/p/made-up-lounge-chair", photoURL: "https://images.example.com/1.jpg",
            estimate: Money(amount: Decimal(string: "0.3")!, currency: "USD"), ledgerReservationID: nil,
            submittedAt: LocalProductCatalogTests.date)
        record.input = digest.map { input(prepared: $0) }
        return record
    }

    private func input(prepared digest: String) -> GenerationInput {
        GenerationInput(
            instruction: "Keep only the chair.", method: .cutOut, sourceSHA256: String(repeating: "c", count: 64),
            sourceURL: "https://images.example.com/1.jpg", preparedSHA256: digest)
    }

    @Test func aKeptInputOutlivesTheWorkFolder() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let work = root.appending(path: "work")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
        let (file, digest) = try preparedImage(in: work)
        #expect(catalog.input(sha256: digest) == nil)
        try catalog.keepInput(file, sha256: digest)
        try FileManager.default.removeItem(at: work)
        let kept = try #require(catalog.input(sha256: digest))
        #expect(kept.path.hasSuffix("catalog/pending/inputs/\(digest).png"))
        #expect(try Data(contentsOf: kept) == Data("made-up prepared image".utf8))
        // Keeping it again is harmless, and leaves no temporary file behind.
        let (again, _) = try preparedImage(in: root)
        try catalog.keepInput(again, sha256: digest)
        let names = try FileManager.default.contentsOfDirectory(atPath: kept.deletingLastPathComponent().path)
        #expect(names == ["\(digest).png"])
        // The pending listing never reads `inputs/` as a record.
        #expect(catalog.pendingGenerations(now: LocalProductCatalogTests.date).isEmpty)
    }

    @Test func keepInputRefusesADigestThatIsNotHex() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let (file, digest) = try preparedImage(in: root)
        for bad in [
            "../" + String(digest.dropFirst(3)), digest.uppercased(), String(digest.dropLast()), digest + "0",
            String(repeating: "g", count: 64),
        ] {
            #expect(throws: CatalogError.self, "\(bad)") { try catalog.keepInput(file, sha256: bad) }
            #expect(catalog.input(sha256: bad) == nil)
        }
        #expect(catalog.input(sha256: digest) == nil)
    }

    @Test func addCopiesTheKeptInputIntoTheEntry() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"), now: { LocalProductCatalogTests.date })
        let (file, digest) = try preparedImage(in: root)
        try catalog.keepInput(file, sha256: digest)
        var kept = draft([gtin, url])
        kept.generationInput = input(prepared: digest)
        let entry = try catalog.add(kept, workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        #expect(entry.generationInput?.preparedFile == GenerationInput.preparedFileName)
        let copied = catalog.url.appending(path: entry.id).appending(path: GenerationInput.preparedFileName)
        #expect(try Data(contentsOf: copied) == Data("made-up prepared image".utf8))
        #expect(try catalog.entry(id: entry.id) == entry)
        // The pending copy stays until its pending record is removed.
        #expect(catalog.input(sha256: digest) != nil)

        // A kept image that is gone: the entry is cataloged with the record and no file.
        var gone = draft([ProductIdentifier.gtin(Self.otherGTIN)!])
        gone.generationInput = input(prepared: String(repeating: "e", count: 64))
        let without = try catalog.add(gone, workingModel: try fakeModel(in: root), fullModel: nil, photos: [])
        #expect(without.generationInput != nil)
        #expect(without.generationInput?.preparedFile == nil)
        #expect(
            FileManager.default.fileExists(
                atPath: catalog.url.appending(path: without.id).appending(path: GenerationInput.preparedFileName).path)
                == false)
    }

    @Test func removingThePendingRecordRemovesItsInput() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let (file, digest) = try preparedImage(in: root)
        try catalog.keepInput(file, sha256: digest)
        try catalog.addPending(pending("made-up-task-a", input: digest))
        try catalog.addPending(pending("made-up-task-b", input: digest))
        #expect(
            catalog.pendingGenerations(now: LocalProductCatalogTests.date).map(\.taskID) == [
                "made-up-task-a", "made-up-task-b",
            ])
        try catalog.removePending(taskID: "made-up-task-a")
        #expect(catalog.input(sha256: digest) != nil)
        try catalog.removePending(taskID: "made-up-task-b")
        #expect(catalog.input(sha256: digest) == nil)
    }

    @Test func anExpiredPendingRecordTakesItsInputWithIt() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LocalProductCatalog(url: root.appending(path: "catalog"))
        let (file, digest) = try preparedImage(in: root)
        try catalog.keepInput(file, sha256: digest)
        try catalog.addPending(pending("made-up-task-c", input: digest))
        let eightDays = LocalProductCatalogTests.date.addingTimeInterval(8 * 86_400)
        #expect(try catalog.pending(matching: [url], now: eightDays) == nil)
        #expect(catalog.input(sha256: digest) == nil)
    }
}
