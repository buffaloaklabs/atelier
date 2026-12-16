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

    @Test func anExpiredEntryIsHiddenAndAnUnexpiredOneShown() throws {
        let registry = try Self.registry()
        let mixed = Self.product(
            "a",
            sources: [
                Self.ref("example-furniture", "1", expiresAt: Self.day8.addingTimeInterval(-100)),
                Self.ref("made-up", "1", expiresAt: nil),
            ])
        let expired = Self.product("b", sources: [Self.ref("example-furniture", "2", expiresAt: Self.day1)])
        let now = Self.day1.addingTimeInterval(2 * 86_400)
        #expect(SuggestionSources.showable([mixed, expired], registry: registry, now: now).map(\.id) == ["a"])
        #expect(
            SuggestionSources.showable([mixed, expired], registry: registry, now: now, includeExpired: true).map(\.id)
                == ["a", "b"])
        #expect(SuggestionSources.unexpired([mixed, expired], now: now).map(\.id) == ["a"])
        #expect(SuggestionSources.unexpired([mixed, expired], now: now, includeExpired: true).count == 2)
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
        #expect(SuggestionSources.unexpired([credited], now: Self.day1).count == 1)
        #expect(SuggestionSources.unexpired([credited], now: Self.day8).isEmpty)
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

    @Test func aProductInsideItsGraceIsKeptAndRevealedByShowExpired() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        let grace = Double(Int(SuggestionConstants.expiredGraceDays.value)) * 86_400
        let registry = try Self.registry()
        // Two days past the refresh deadline, inside the week of grace: nothing goes.
        let inside = Self.day8.addingTimeInterval(2 * 86_400)
        let kept = try fixture.store.purgeExpired(now: inside, registry: registry)
        #expect(kept.isEmpty)
        #expect(try fixture.store.products().count == 3)
        #expect(fixture.exists(fixture.catalogFile("example-furniture")))
        let products = try fixture.store.products()
        let gone = try #require(products.first { $0.id == "gone" })
        #expect(SuggestionAttribution.isExpired(gone, now: inside, registry: registry))
        #expect(!SuggestionSources.showable(products, registry: registry, now: inside).contains { $0.id == "gone" })
        #expect(
            SuggestionSources.showable(products, registry: registry, now: inside, includeExpired: true)
                .contains { $0.id == "gone" })
        // Past the grace a long session no longer shows it either, and the purge removes it with what it owns.
        let after = Self.day8.addingTimeInterval(grace)
        #expect(
            !SuggestionSources.showable(products, registry: registry, now: after, includeExpired: true)
                .contains { $0.id == "gone" })
        let summary = try fixture.store.purgeExpired(now: after, registry: registry)
        #expect(summary.productsDropped == 1 && summary.filesDeleted == 1 && summary.photosDeleted == 1)
        #expect(!fixture.exists(fixture.photo("gone")))
        #expect(try fixture.store.judgments()["gone"] == nil)
        #expect(try fixture.store.products().map(\.id) == ["shared", "other"])
    }

    @Test func aSourcesShorterRemovalDeadlineCapsTheGrace() throws {
        let store = try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture")
                .replacingOccurrences(of: "\"refreshDays\":7", with: "\"refreshDays\":7,\"removalDeadlineDays\":3"),
            "example-credit/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-credit"),
        ])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.graceDays(of: "example-furniture") == 3)
        // No stated deadline, and a source the registry does not know, get the host's constant.
        #expect(registry.graceDays(of: "example-credit") == 7)
        #expect(registry.graceDays(of: "example-unknown") == 7)
    }

    @Test func anOwnersTighteningOfTheRemovalDeadlineCapsTheGraceThroughLoadInstalled() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("grace-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        var mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        mock.refreshDays = 7
        let plugins = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { Self.day1 })
        _ = try installer.accept(try await installer.prepare(.folder(try mock.write(in: scratch))))
        let store = SuggestionStore(dataDirectory: data)
        let transport: StandInTransport = mock.transport()
        _ = try await PluginRunner(
            store: store, plugins: plugins, transport: transport, secrets: InMemoryPluginSecrets(), now: { Self.day1 },
            sleep: { _ in }
        ).run("example-lamps")
        #expect(SourceRegistry.loadInstalled(store: store).graceDays(of: "example-lamps") == 7)
        try plugins.updateTrust { $0.plugins["example-lamps"]?.tightenings.removalDeadlineDays = 2 }
        #expect(SourceRegistry.loadInstalled(store: store).graceDays(of: "example-lamps") == 2)
    }

    @Test func purgeKeepsAProductAnotherSourceStillLists() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        let summary = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        let after = try fixture.store.products()
        let shared = try #require(after.first { $0.id == "shared" })
        #expect(shared.sources.map(\.source) == ["made-up"])
        #expect(fixture.exists(fixture.photo("shared")))
        #expect(try fixture.store.judgments()["shared"] != nil)
        #expect(summary.sourceEntriesDropped == 2)
        #expect(summary.productsDropped == 1)
    }

    @Test func purgeLeavesNoPhotoJudgmentOrFile() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        let summary = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        #expect(try fixture.store.products().map(\.id) == ["shared", "other"])
        #expect(!fixture.exists(fixture.photo("gone")))
        #expect(try fixture.store.judgments()["gone"] == nil)
        // Every example-furniture entry was expired, so its catalog file goes; the owner's other files stay.
        #expect(!fixture.exists(fixture.catalogFile("example-furniture")))
        #expect(
            fixture.exists(fixture.store.sourceFolder("example-furniture").appending(path: "feed-notes.txt")))
        #expect(
            summary
                == SourcePurgeSummary(
                    productsDropped: 1, sourceEntriesDropped: 2, filesDeleted: 1, photosDeleted: 1,
                    judgmentsDeleted: 1))
    }

    @Test func aSourceWithALiveEntryKeepsItsFiles() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        var products = fixture.products
        products.append(
            Self.product(
                "live",
                sources: [Self.ref("example-furniture", "live", expiresAt: Self.day8.addingTimeInterval(86_400))])
        )
        try fixture.store.write(products: products)
        _ = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        #expect(fixture.exists(fixture.catalogFile("example-furniture")))
        #expect(try fixture.store.products().map(\.id) == ["shared", "other", "live"])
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

    @Test func purgeIsIdempotent() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        _ = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        let before = try Data(contentsOf: fixture.store.productsFile)
        let again = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        #expect(again.isEmpty)
        #expect(try Data(contentsOf: fixture.store.productsFile) == before)
    }

    @Test func purgeWithNoIndexIsEmpty() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(try store.purgeExpired(now: Self.day8, graceDays: { _ in 0 }).isEmpty)
        #expect(try store.removeSource("example-furniture").isEmpty)
    }

    @Test func purgeDoesNotTouchOtherJudgments() throws {
        let fixture = try Self.fixture(furnitureExpiresAt: Self.day8)
        let lines = String(decoding: try Data(contentsOf: fixture.store.judgmentsFile), as: UTF8.self)
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let survivors = lines.filter { !$0.contains("\"productID\":\"gone\"") }
        _ = try fixture.store.purgeExpired(now: Self.day8, graceDays: { _ in 0 })
        let after = String(decoding: try Data(contentsOf: fixture.store.judgmentsFile), as: UTF8.self)
        #expect(after == survivors.map { $0 + "\n" }.joined())
        #expect(survivors.count == 2)
    }
}
