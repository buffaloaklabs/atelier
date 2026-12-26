import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The checked-in made-up catalog file, end to end through the index pass, the matcher and expiry (decisions 910 to
/// 913): a stand-in judge and no kind model, a temporary store, no network.
@Suite("CatalogEndToEnd")
struct CatalogEndToEndTests {
    static let catalogURL = repoRoot.appending(
        path: "Fixtures/suggestions/made-up-catalog.catalog.jsonl")
    static let fetched = Date(timeIntervalSince1970: 1_797_120_000)

    static func catalogData() throws -> Data { try Data(contentsOf: catalogURL) }

    /// A store holding `files` under `sources/<folder>/<name>`.
    static func store(catalog name: String = "2026-12-15.catalog.jsonl", data: Data? = nil) throws -> SuggestionStore {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try install(data ?? catalogData(), as: name, source: "example-furniture", in: store)
        return store
    }

    static func install(_ data: Data, as name: String, source: String, in store: SuggestionStore) throws {
        let folder = store.sourceFolder(source)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name))
    }

    /// The pass the CLI makes for a catalog source: the file's records, its `complete`, a stamp from its terms.
    static func index(_ source: String, file: URL, store: SuggestionStore, at date: Date = fetched) async throws {
        let registry = SourceRegistry.load(store: store)
        let plugin = try #require(registry.source(id: source))
        let catalog = CatalogReader.read(try Data(contentsOf: file), expectedSource: source)
        let header = try #require(catalog.header)
        let pass = SuggestionIndexPass(
            store: store, source: plugin, records: catalog.products.map(FeedRecord.init), problems: catalog.problems,
            complete: header.complete,
            stamp: SourceStamp(
                fetchedAt: date, refreshDays: header.terms.refreshDays, termsVersion: header.termsVersion),
            judge: SuggestionIndexPassTests.Recorder().judge(), kindProposer: nil, transport: nil, limit: nil,
            now: { date })
        let log = try SuggestionPassLog.create(in: store, source: source, date: date)
        _ = try await pass.run(log: log)
    }

    static func newest(_ store: SuggestionStore) throws -> URL {
        try #require(SourceRegistry.newestCatalogFile(in: store.sourceFolder("example-furniture")))
    }

    static let armchair = PlacedItem(
        id: "chair-1", kind: .armchair, name: "Chair", size: ItemSize(width: 0.8, depth: 0.85, height: 0.85),
        position: Vec2(x: 1, z: 1), yawDegrees: 0, placedBy: .user)

    @Test func theMadeUpCatalogReadsCleanly() throws {
        let result = CatalogReader.read(try Self.catalogData(), expectedSource: "example-furniture")
        #expect(result.problems.isEmpty, "\(result.problems)")
        #expect(result.products.count == 6)
        #expect(result.deletes == ["EX-0999"])
        let header = try #require(result.header)
        #expect(header.source == "example-furniture")
        #expect(header.complete)
        #expect(header.terms.refreshDays == 7)
        #expect(header.terms.mayKeepPhotos && header.terms.mayShowInApp && header.terms.mayStoreProducts)
        #expect(result.products.filter { !$0.options.isEmpty }.count == 2)
        #expect(result.products.allSatisfy { $0.pageURL.contains("example.com") })
    }

    @Test func theCatalogIndexesAndMatches() async throws {
        let store = try Self.store()
        try await Self.index("example-furniture", file: try Self.newest(store), store: store)
        let products = try store.products()
        #expect(products.count == 6)
        let judgments = try store.judgments()
        let sofas = SuggestionMatcher.candidates(
            SuggestionQuery(item: SuggestionMatcherTests.sofa, profile: nil), products: products, judgments: judgments)
        let harbor = try #require(sofas.candidates.first { $0.product.name == "Example Harbor Sofa" })
        let width = try #require(harbor.product.size?.width)
        #expect(abs(width - 84 * 0.0254) < 0.0005)
        #expect(harbor.product.size?.readFrom == .fields)
        // The description-only sofa reads its size from the text; the one with no size is hidden as unknown.
        let cloud = try #require(sofas.candidates.first { $0.product.name == "Example Cloud Sofa" })
        #expect(cloud.product.size?.readFrom == .text)
        #expect(!sofas.candidates.contains { $0.product.name == "Example Daybed Sofa" })
        #expect(sofas.hidden.sizeUnknown == 1)
        // The chair is priced in euros, so a US dollar budget hides it as unpriced.
        let chair = try #require(products.first { $0.name == "Example Lounge Chair" })
        #expect(chair.usdPrice == nil)
        let budgeted = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.armchair, profile: nil, budget: Money(amount: 1000, currency: "USD")),
            products: products, judgments: judgments)
        #expect(budgeted.candidates.isEmpty)
        #expect(budgeted.hidden.unpriced == 1)
    }

    @Test func theCatalogAndTheMadeUpFeedCoexist() async throws {
        let store = try Self.store()
        let feed = try Data(contentsOf: FeedReaderTests.feedURL)
        try Self.install(feed, as: "feed-2026-12-13.csv", source: "made-up", in: store)
        let records = MadeUpFeedReader.read(feed).records
        let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Self.fetched)
        _ = try await SuggestionIndexPass(
            store: store, source: MadeUpFeedSource(), records: records,
            judge: SuggestionIndexPassTests.Recorder().judge(), kindProposer: nil, transport: nil, limit: nil,
            now: { Self.fetched }
        ).run(log: log)
        try await Self.index("example-furniture", file: try Self.newest(store), store: store)
        let products = try store.products()
        #expect(products.filter { $0.sources.first?.source == "made-up" }.count == records.count)
        #expect(products.filter { $0.sources.first?.source == "example-furniture" }.count == 6)
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up", "example-furniture"])
        #expect(registry.problems.isEmpty)
        // Only the catalog's entries are stamped; the made-up feed's are never out of date.
        let shown = SuggestionSources.showable(
            products, registry: registry, now: Self.fetched.addingTimeInterval(8 * 86_400))
        #expect(shown.count == records.count + 6)
        #expect(
            SuggestionAttribution.outOfDateSources(
                of: shown, registry: registry, now: Self.fetched.addingTimeInterval(8 * 86_400)
            ).count == 1)
    }

    @Test func aSecondPassWithLessDoesNotDropWhenIncomplete() async throws {
        let store = try Self.store()
        try await Self.index("example-furniture", file: try Self.newest(store), store: store)
        let lines = String(decoding: try Self.catalogData(), as: UTF8.self).split(separator: "\n").map(String.init)
        let partial =
            ([lines[0].replacingOccurrences(of: "\"complete\":true", with: "\"complete\":false")] + lines[1...2])
            .joined(separator: "\n") + "\n"
        try Self.install(Data(partial.utf8), as: "2026-12-16.catalog.jsonl", source: "example-furniture", in: store)
        let later = Self.fetched.addingTimeInterval(86_400)
        try await Self.index("example-furniture", file: try Self.newest(store), store: store, at: later)
        let products = try store.products()
        #expect(products.count == 6)
        #expect(products.first { $0.name == "Example Harbor Sofa" }?.sources.first?.fetchedAt == later)
        #expect(products.first { $0.name == "Example Wool Rug" }?.sources.first?.fetchedAt == Self.fetched)
        // The same two products in a complete file drop the other four.
        let complete = partial.replacingOccurrences(of: "\"complete\":false", with: "\"complete\":true")
        try Self.install(Data(complete.utf8), as: "2026-12-17.catalog.jsonl", source: "example-furniture", in: store)
        try await Self.index("example-furniture", file: try Self.newest(store), store: store, at: later)
        #expect(try store.products().count == 2)
    }

    @Test func expiryFollowsTheHeader() async throws {
        let store = try Self.store()
        try await Self.index("example-furniture", file: try Self.newest(store), store: store)
        let registry = SourceRegistry.load(store: store)
        let products = try store.products()
        let expiry = Self.fetched.addingTimeInterval(7 * 86_400)
        #expect(products.allSatisfy { $0.sources.first?.expiresAt == expiry })
        #expect(
            SuggestionSources.showable(products, registry: registry, now: expiry.addingTimeInterval(-1)).count == 6)
        // Out of date, they are all still shown, and say so (decision 1868).
        let old = SuggestionSources.showable(products, registry: registry, now: expiry)
        #expect(old.count == 6)
        #expect(old.allSatisfy { SuggestionAttribution.isOutOfDate($0, now: expiry, registry: registry) })
    }

    @Test func variantsAreStoredButNotMatched() async throws {
        let store = try Self.store()
        try await Self.index("example-furniture", file: try Self.newest(store), store: store)
        let harbor = try #require(try store.products().first { $0.name == "Example Harbor Sofa" })
        // The base size, not its Oat variant's wider one; the variant's GTIN is not one of its identifiers.
        let width = try #require(harbor.size?.width)
        #expect(abs(width - 84 * 0.0254) < 0.0005)
        #expect(!harbor.identifiers.contains(.gtin("02000000001030")))
        #expect(harbor.identifiers.contains(.gtin("02000000001012")))
        #expect(harbor.usdPrice?.amount == 1899)
        // The file itself still holds them.
        let read = CatalogReader.read(try Self.catalogData(), expectedSource: "example-furniture")
        let sofa = try #require(read.products.first { $0.itemID == "EX-1001" })
        #expect(sofa.variants.count == 2 && sofa.options.count == 1)
    }
}
