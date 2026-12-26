import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

@Suite("SourceExpiry")
struct SourceExpiryTests {
    static let day1 = Date(timeIntervalSince1970: 1_797_000_000)
    static let day8 = day1.addingTimeInterval(7 * 86_400)

    static func ref(_ source: String, _ id: String, expiresAt: Date?) -> ProductSourceRef {
        ProductSourceRef(source: source, itemID: id, fetchedAt: day1, expiresAt: expiresAt, termsVersion: "1")
    }

    static func product(_ id: String, sources: [ProductSourceRef]) -> SuggestionProduct {
        var product = SuggestionMatcherTests.product(id)
        product.sources = sources
        return product
    }

    static func registry(attributionFor credited: Bool = false) throws -> SourceRegistry {
        let store = try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture"),
            "example-credit/2026-12-01.catalog.jsonl":
                SourceRegistryTests.header(source: "example-credit", attribution: "Example Co."),
        ])
        return SourceRegistry.load(store: store)
    }

    /// Age hides nothing (decision 1868): an out-of-date product stays listed, however long ago it was fetched, and only
    /// gives way to a current entry of the same product.
    @Test func anOutOfDateProductIsListedAndACurrentEntryIsPreferred() throws {
        let registry = try Self.registry()
        let mixed = Self.product(
            "a",
            sources: [
                Self.ref("example-furniture", "1", expiresAt: Self.day8.addingTimeInterval(-100)),
                Self.ref("made-up", "1", expiresAt: nil),
            ])
        let old = Self.product("b", sources: [Self.ref("example-furniture", "2", expiresAt: Self.day1)])
        for days in [2.0, 30, 400] {
            let now = Self.day8.addingTimeInterval(days * 86_400)
            for shown in [
                SuggestionSources.showable([mixed, old], registry: registry, now: now),
                SuggestionSources.listed([mixed, old], now: now),
            ] {
                #expect(shown.map(\.id) == ["a", "b"])
                #expect(shown[0].sources.map(\.source) == ["made-up"])
            }
        }
    }

    @Test func theBoundaryIsInclusive() {
        let entry = Self.ref("example-furniture", "1", expiresAt: Self.day8)
        #expect(entry.isExpired(at: Self.day8))
        #expect(!entry.isExpired(at: Self.day8.addingTimeInterval(-1)))
        #expect(entry.isExpired(at: Self.day8.addingTimeInterval(1)))
    }

    @Test func noRefreshDaysNeverExpires() {
        #expect(!Self.ref("example-furniture", "1", expiresAt: nil).isExpired(at: .distantFuture))
        #expect(!ProductSourceRef(source: "made-up", itemID: "1").isExpired(at: .distantFuture))
    }

    @Test func anAttributionSourceIsShownInTheStudio() throws {
        let registry = try Self.registry()
        let credited = Self.product("c", sources: [Self.ref("example-credit", "1", expiresAt: Self.day8)])
        #expect(SuggestionSources.showable([credited], registry: registry, now: Self.day1).count == 1)
        #expect(SuggestionSources.listed([credited], now: Self.day8).count == 1)
    }

    /// A store holding two sources' products, photos, judgments and catalog files.
    struct Fixture {
        var store: SuggestionStore
        var products: [SuggestionProduct]

        func photo(_ id: String) -> URL { store.photos.appending(path: "\(id).jpg") }
        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        func catalogFile(_ source: String) -> URL {
            store.sourceFolder(source).appending(path: "2026-12-01.catalog.jsonl")
        }
    }

    /// `shared` lists example-furniture (expired) and made-up (live); `gone` only example-furniture (expired);
    /// `other` only made-up; `live` only example-furniture (live) in a second pass, kept apart by its entry.
    static func fixture(furnitureExpiresAt: Date) throws -> Fixture {
        let store = try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture"),
            "example-furniture/feed-notes.txt": "owner's note",
            "made-up/2026-12-01.csv": "id,title,link\n",
        ])
        let expired = Self.ref("example-furniture", "gone", expiresAt: furnitureExpiresAt)
        let products = [
            product("shared", sources: [expired, ref("made-up", "shared", expiresAt: nil)]),
            product("gone", sources: [ref("example-furniture", "gone2", expiresAt: furnitureExpiresAt)]),
            product("other", sources: [ref("made-up", "other", expiresAt: nil)]),
        ]
        try store.write(products: products)
        let fixture = Fixture(store: store, products: products)
        try FileManager.default.createDirectory(at: store.photos, withIntermediateDirectories: true)
        for product in products { try Data("jpg".utf8).write(to: fixture.photo(product.id)) }
        for product in products { try store.appendJudgment(SuggestionStoreTests.judgment(product.id)) }
        return fixture
    }

    @Test func removeSourceDeletesEverythingItOwns() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8.addingTimeInterval(86_400 * 30))
        let pass = fixture.store.passes.appending(path: "2026-12-01-example-furniture", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: pass, withIntermediateDirectories: true)
        try Data("jpg".utf8).write(to: pass.appending(path: "gone.jpg"))
        try Data("jpg".utf8).write(to: pass.appending(path: "other.jpg"))
        let summary = try fixture.store.removeSource("example-furniture")
        #expect(try fixture.store.products().map(\.id) == ["shared", "other"])
        #expect(try fixture.store.products().flatMap { $0.sources.map(\.source) } == ["made-up", "made-up"])
        #expect(!fixture.exists(fixture.photo("gone")))
        #expect(!fixture.exists(pass.appending(path: "gone.jpg")))
        #expect(fixture.exists(pass.appending(path: "other.jpg")))
        #expect(fixture.exists(fixture.photo("other")) && fixture.exists(fixture.photo("shared")))
        #expect(!fixture.exists(fixture.catalogFile("example-furniture")))
        #expect(fixture.exists(fixture.store.sourceFolder("made-up").appending(path: "2026-12-01.csv")))
        #expect(try fixture.store.judgments()["gone"] == nil)
        #expect(try fixture.store.judgments()["other"] != nil)
        #expect(summary.productsDropped == 1 && summary.sourceEntriesDropped == 2 && summary.filesDeleted == 1)
        #expect(summary.photosDeleted == 2 && summary.judgmentsDeleted == 1)
    }

    @Test func removalWithNoIndexIsEmpty() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(try store.removeSource("example-furniture").isEmpty)
    }

    @Test func removalDoesNotTouchOtherJudgments() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        let lines = String(decoding: try Data(contentsOf: fixture.store.judgmentsFile), as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let survivors = lines.filter { !$0.contains("\"productID\":\"gone\"") }
        _ = try fixture.store.removeSource("example-furniture")
        let after = String(decoding: try Data(contentsOf: fixture.store.judgmentsFile), as: UTF8.self)
        #expect(after == survivors.map { $0 + "\n" }.joined())
        #expect(survivors.count == 2)
    }
}
