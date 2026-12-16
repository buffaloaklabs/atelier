import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Sizes read from product pages (decisions 981 to 985): Core's reading to a record, the index's file, and their
/// removal with their entries. Made-up products only.
struct SuggestionPageSizeTests {
    static let read = Date(timeIntervalSince1970: 1_800_000_000)

    static func record(_ source: String, _ itemID: String, width: Double = 2.2) -> PageSizeRecord {
        PageSizeRecord(
            source: source, itemID: itemID, productID: itemID, width: width, depth: 0.95, height: 0.8,
            pageURL: "https://shop.example.com/\(itemID)", readAt: read)
    }

    @Test func thePageNeedsAWidthAndADepth() {
        var product = SuggestionMatcherTests.product("daybed", width: nil, depth: nil)
        product.affiliateURL = "https://track.example.com/daybed"
        let none = SuggestionPageSizeReading.record(
            from: StructuredDimensions(width: ReadValue(value: 2.1, quote: "W 83 in")), product: product,
            readAt: Self.read)
        #expect(none == nil)
        let dimensions = StructuredDimensions(
            width: ReadValue(value: 2.1, quote: "W 83 in"), depth: ReadValue(value: 0.9, quote: "D 35 in"))
        let record = SuggestionPageSizeReading.record(from: dimensions, product: product, readAt: Self.read)
        #expect(record?.width == 2.1 && record?.depth == 0.9 && record?.height == nil)
        #expect(record?.source == "made-up" && record?.itemID == "daybed")
        // The product's page, never its affiliate link.
        #expect(record?.pageURL == "https://shop.example.com/daybed")
    }

    @Test func aRecordIsKeptAndReplacedBySourceAndItem() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        #expect(try store.pageSizes().isEmpty)
        try store.recordPageSize(Self.record("made-up", "a"))
        try store.recordPageSize(Self.record("made-up", "b"))
        try store.recordPageSize(Self.record("made-up", "a", width: 2.0))
        let sizes = try store.pageSizes()
        #expect(sizes.map(\.itemID) == ["a", "b"])
        #expect(sizes.first?.width == 2.0)
        #expect(sizes.first?.readAt == Self.read)
    }

    @Test func aNewerFileIsRefused() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data(#"{"schemaVersion": 2, "sizes": []}"#.utf8).write(to: store.pageSizesFile)
        #expect(throws: SuggestionStoreError.newerVersion(path: store.pageSizesFile.path, version: 2)) {
            try store.pageSizes()
        }
    }

    /// A size read from a page goes with its entry when the entry expires past its grace (decision 985).
    @Test func thePurgeDropsTheSizesOfTheEntriesItDrops() throws {
        let fixture = try SourceExpiryTests.fixture(furnitureExpiresAt: SourceExpiryTests.day8)
        try fixture.store.recordPageSize(Self.record("example-furniture", "gone2"))
        try fixture.store.recordPageSize(Self.record("made-up", "other"))
        let summary = try fixture.store.purgeExpired(now: SourceExpiryTests.day8, graceDays: { _ in 0 })
        #expect(summary.pageSizesDeleted == 1)
        #expect(try fixture.store.pageSizes().map(\.itemID) == ["other"])
    }

    @Test func removingASourceDropsItsSizes() throws {
        let later = SourceExpiryTests.day8.addingTimeInterval(86_400 * 30)
        let fixture = try SourceExpiryTests.fixture(furnitureExpiresAt: later)
        try fixture.store.recordPageSize(Self.record("example-furniture", "gone2"))
        // A size of the source no product lists any more goes too.
        try fixture.store.recordPageSize(Self.record("example-furniture", "dropped-earlier"))
        try fixture.store.recordPageSize(Self.record("made-up", "other"))
        let summary = try fixture.store.removeSource("example-furniture")
        #expect(summary.pageSizesDeleted == 2)
        #expect(summary.removalWords.contains(", 2 sizes read from pages and "))
        #expect(summary.purgeWords.contains("2 sizes read from pages, "))
        #expect(!SourcePurgeSummary(productsDropped: 1).removalWords.contains("sizes read from pages"))
        #expect(
            SourcePurgeSummary(productsDropped: 1, filesDeleted: 1).removalWords
                == "1 products, 0 photos, 0 judgments and 1 catalog files deleted")
        #expect(try fixture.store.pageSizes().map(\.source) == ["made-up"])
    }

    /// A page size lives in its own file: writing the products, as a run's indexing does, never carries it.
    @Test func aPageSizeNeverReachesTheProductsFile() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let product = SuggestionMatcherTests.product("daybed", width: nil, depth: nil)
        try store.write(products: [product])
        try store.recordPageSize(Self.record("made-up", "daybed"))
        try store.updateProducts { $0 }
        #expect(try store.products().first?.size == nil)
        let text = try String(contentsOf: store.productsFile, encoding: .utf8)
        #expect(!text.contains("\"page\""))
    }

    @Test func theMadeUpScriptHasAProductSizedFromItsPage() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let root = try FixtureCatalog().root
        try SuggestionScript.read(root.appending(path: "studio/suggestion-script.json"))
            .install(into: store, fixturesRoot: root, profiles: [])
        let sizes = try store.pageSizes()
        #expect(sizes.map(\.itemID) == ["MU-0101"])
        let products = try store.products()
        let sized = try #require(products.first { $0.id == sizes[0].productID })
        #expect(sized.size == nil)
        #expect(sized.pageURL.hasPrefix("https://shop.example.com/"))
        #expect(products.contains { $0.sources.first?.itemID == "MU-0102" && $0.size == nil })
    }
}
