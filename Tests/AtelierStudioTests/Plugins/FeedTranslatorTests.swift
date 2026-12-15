import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("FeedTranslator")
struct FeedTranslatorTests {
    static let fetched = Date(timeIntervalSince1970: 1_797_315_300)
    static let secret = "tok_9f8e7d6c"
    static let gate = URLGate(hosts: ["img.example.com"])

    static func feed(
        format: PluginFeed.Format = .csv, delimiter: String? = nil, defaultUnit: PluginFeed.LengthUnit? = nil,
        fields extra: [String: FieldMapping] = [:]
    ) -> PluginFeed {
        var fields: [String: FieldMapping] = [
            "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
        ]
        for (key, value) in extra { fields[key] = value }
        return PluginFeed(
            url: "https://feeds.example.com/x.csv", format: format, delimiter: delimiter, defaultUnit: defaultUnit,
            fields: fields)
    }

    static func translate(
        _ text: String, feed: PluginFeed = feed(), maxRecords: Int = 100, secrets: [String] = []
    ) -> TranslationResult {
        FeedTranslator.translate(
            Data(text.utf8), feed: feed, source: "example-feed", fetchedAt: fetched, maxRecords: maxRecords,
            gate: gate, redactor: SecretRedactor(secrets: secrets))
    }

    @Test func eachMappingKindReadsItsCell() throws {
        let feed = Self.feed(fields: [
            "maker": .spec(FieldSpec(constant: "Example Maker")),
            "category": .column("type"),
            "photos": .spec(FieldSpec(columns: ["image", "more"], split: ",")),
            "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) [A-Z]{3}$", group: 1)),
            "offers.currency": .spec(FieldSpec(column: "price", pattern: "([A-Z]{3})$", group: 1)),
            "identifiers.gtin": .column("gtin"), "evidence.color": .column("color"),
        ])
        let csv = """
            id,title,link,type,image,more,price,gtin,color
            A1,Example Sofa,https://shop.example.com/p/a1,Sofas,https://img.example.com/1.jpg,"https://img.example.com/2.jpg, https://img.example.com/3.jpg",1899.00 USD,0614141999996,Oat
            """
        let result = Self.translate(csv, feed: feed)
        let product = try #require(result.products.first)
        #expect(result.products.count == 1 && result.problems.isEmpty, "\(result.problems)")
        #expect(product.source == "example-feed" && product.itemID == "A1" && product.name == "Example Sofa")
        #expect(product.maker == "Example Maker" && product.category == "Sofas")
        #expect(
            product.photos.map(\.url) == [
                "https://img.example.com/1.jpg", "https://img.example.com/2.jpg", "https://img.example.com/3.jpg",
            ])
        #expect(product.offers == [CatalogOffer(amount: "1899.00", currency: "USD", seenAt: Self.fetched)])
        #expect(product.identifiers == [CatalogIdentifier(kind: .gtin, value: "0614141999996")])
        #expect(product.evidence == ["color": "Oat"])
    }

    @Test func aBareDimensionTakesTheDefaultUnitAndAUnitedOneKeepsItsOwn() throws {
        let fields: [String: FieldMapping] = [
            "dimensions.width": .column("w"), "dimensions.depth": .column("d"),
            "dimensions.height": .spec(FieldSpec(column: "h", unit: .cm)),
        ]
        let csv = "id,title,link,w,d,h\nA1,Example,https://shop.example.com/p/1,84,213 cm,90\n"
        let withDefault = Self.translate(csv, feed: Self.feed(defaultUnit: .in, fields: fields))
        let size = try #require(withDefault.products.first?.dimensions)
        #expect(size == FeedDimensionsText(width: "84 in", depth: "213 cm", height: "90 cm"))
        let without = Self.translate(csv, feed: Self.feed(fields: fields))
        #expect(without.products.first?.dimensions == FeedDimensionsText(depth: "213 cm", height: "90 cm"))
        #expect(without.problems.contains { $0.contains("no unit") })
    }

    @Test func tabsAndBomsAndQuotedCommasRead() throws {
        let tsv = "\u{FEFF}id\ttitle\tlink\nA1\tExample, Sofa\thttps://shop.example.com/p/1\n"
        let result = Self.translate(tsv, feed: Self.feed(format: .tsv))
        #expect(result.products.first?.name == "Example, Sofa")
        let custom = Self.translate(
            "id;title;link\nA1;\"Example; Sofa\";https://shop.example.com/p/1\n", feed: Self.feed(delimiter: ";"))
        #expect(custom.products.first?.name == "Example; Sofa")
        let quoted = Self.translate("id,title,link\nA1,\"Example, \"\"Big\"\" Sofa\",https://shop.example.com/p/1\n")
        #expect(quoted.products.first?.name == "Example, \"Big\" Sofa")
    }

    @Test func aRowWithoutARequiredFieldIsSkippedAndNamed() {
        let csv = "id,title,link\nA1,,https://shop.example.com/p/1\nA2,Example,https://shop.example.com/p/2\n"
        let result = Self.translate(csv)
        #expect(result.products.map(\.itemID) == ["A2"])
        #expect(result.invalidRows == 1 && result.rows == 2)
        #expect(result.problems.contains { $0.hasPrefix("Line 2:") })
    }

    @Test func aDuplicateItemKeepsTheFirst() {
        let csv = "id,title,link\nA1,First,https://shop.example.com/p/1\nA1,Second,https://shop.example.com/p/2\n"
        let result = Self.translate(csv)
        #expect(result.products.map(\.name) == ["First"])
        #expect(result.problems.contains { $0.contains("listed twice") })
    }

    @Test func aRaggedRowIsSkipped() {
        let csv = "id,title,link\nA1,Example\nA2,Example,https://shop.example.com/p/2\n"
        let result = Self.translate(csv)
        #expect(result.products.map(\.itemID) == ["A2"] && result.invalidRows == 1)
    }

    @Test func aRowTooLongForACatalogLineIsDroppedAndCounted() {
        let feed = Self.feed(fields: ["description": .column("about")])
        let huge = String(repeating: "x", count: CatalogReader.maximumLineBytes + 10)
        let csv =
            "id,title,link,about\nA1,Example,https://shop.example.com/p/1,\(huge)\nA2,Example,https://shop.example.com/p/2,ok\n"
        let result = Self.translate(csv, feed: feed)
        #expect(result.products.map(\.itemID) == ["A2"] && result.invalidRows == 1 && result.rows == 2)
        #expect(result.problems.contains { $0.contains("over") && $0.contains("skipped") })
        // What it wrote reads back whole.
        let header = CatalogHeader(
            source: "example-feed", termsVersion: "2026-12-01", complete: true,
            terms: CatalogTerms(
                mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false, mayShowInApp: true,
                refreshDays: 7, automatedAccess: .feed),
            fetchedAt: Self.fetched)
        let data = try? CatalogWriter.encode(header: header, products: result.products)
        #expect(CatalogReader.read(data ?? Data(), expectedSource: "example-feed").problems.isEmpty)
    }

    @Test func aPatternThatDoesNotMatchLeavesTheFieldOut() {
        let feed = Self.feed(fields: [
            "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) USD$", group: 1))
        ])
        let result = Self.translate(
            "id,title,link,price\nA1,Example,https://shop.example.com/p/1,call us\n", feed: feed)
        #expect(result.products.first?.offers.isEmpty == true)
        #expect(result.invalidRows == 0)
    }

    @Test func aCellOverTheInputLimitIsNotMatched() {
        let feed = Self.feed(fields: ["category": .spec(FieldSpec(column: "type", pattern: "(a+)", group: 1))])
        let long = String(repeating: "a", count: PluginCeilings.patternInputLimit + 1)
        let result = Self.translate("id,title,link,type\nA1,Example,https://shop.example.com/p/1,\(long)\n", feed: feed)
        #expect(result.products.first?.category == nil)
        #expect(result.problems.contains { $0.contains("longer than") })
        let ok = Self.translate(
            "id,title,link,type\nA1,Example,https://shop.example.com/p/1,\(String(long.dropLast()))\n", feed: feed)
        #expect(ok.products.first?.category?.count == PluginCeilings.patternInputLimit)
    }

    @Test func anOfferWithoutACurrencyIsDropped() {
        let feed = Self.feed(fields: ["offers.amount": .column("price")])
        let result = Self.translate("id,title,link,price\nA1,Example,https://shop.example.com/p/1,19.00\n", feed: feed)
        #expect(result.products.first?.offers.isEmpty == true && result.products.count == 1)
        #expect(result.problems.contains { $0.contains("not both") })
        let words = Self.feed(fields: [
            "offers.amount": .spec(FieldSpec(constant: "lots")), "offers.currency": .spec(FieldSpec(constant: "USD")),
        ])
        #expect(
            Self.translate("id,title,link\nA1,Example,https://shop.example.com/p/1\n", feed: words).products[0].offers
                .isEmpty)
    }

    @Test func aPhotoOnAnUndeclaredHostIsDroppedButTheRecordStays() {
        let feed = Self.feed(fields: ["photos": .spec(FieldSpec(columns: ["a", "b"]))])
        let csv =
            "id,title,link,a,b\nA1,Example,https://shop.example.com/p/1,https://cdn.example.net/1.jpg,https://img.example.com/2.jpg\n"
        let result = Self.translate(csv, feed: feed)
        #expect(result.products.first?.photos.map(\.url) == ["https://img.example.com/2.jpg"])
        #expect(result.problems.contains { $0.contains("cdn.example.net") })
    }

    @Test func aSecretInsideARecordUrlNeverReachesAProduct() throws {
        let feed = Self.feed(fields: ["photos": .column("image")])
        let csv = """
            id,title,link,image,\(Self.secret)
            A1,Example,https://shop.example.com/p/1?token=\(Self.secret),https://img.example.com/1.jpg,x
            A2,Example,https://shop.example.com/p/2,https://img.example.com/2.jpg?token=\(Self.secret),y
            A3,Example,https://shop.example.com/p/3,https://img.example.com/3.jpg,z
            """
        let result = Self.translate(csv, feed: feed, secrets: [Self.secret])
        #expect(result.products.map(\.itemID) == ["A2", "A3"])
        #expect(result.products[0].photos.isEmpty && result.products[1].photos.count == 1)
        let everything =
            result.problems + result.unmappedColumns
            + result.products.flatMap { product in
                [product.pageURL] + product.photos.map(\.url) + [product.name]
            }
        for text in everything { #expect(!text.contains(Self.secret), "\(text)") }
    }

    @Test func stopsAtMaxRecords() {
        let rows = (1...5).map { "A\($0),Example \($0),https://shop.example.com/p/\($0)" }
        let csv = "id,title,link\n" + rows.joined(separator: "\n") + "\n"
        let result = Self.translate(csv, maxRecords: 3)
        #expect(result.products.count == 3 && result.stoppedAtMaximum)
        let exact = Self.translate(csv, maxRecords: 5)
        #expect(exact.products.count == 5 && !exact.stoppedAtMaximum)
    }

    @Test func unmappedColumnsAreReported() {
        let result = Self.translate("id,title,link,extra,Other\nA1,Example,https://shop.example.com/p/1,x,y\n")
        #expect(result.unmappedColumns == ["extra", "Other"])
    }

    @Test func aMappedColumnTheFeedLacksIsNamed() {
        let feed = Self.feed(fields: ["maker": .column("brand")])
        let result = Self.translate("id,title,link\nA1,Example,https://shop.example.com/p/1\n", feed: feed)
        #expect(result.problems.contains { $0.contains("brand") })
        #expect(result.products.count == 1 && result.products[0].maker == nil)
    }

    @Test func aHeaderOnlyOrEmptyFeedHasNoRows() {
        #expect(Self.translate("id,title,link\n").rows == 0)
        let empty = Self.translate("")
        #expect(empty.products.isEmpty && !empty.problems.isEmpty)
    }

    @Test func aPageLinkThatIsNotPublicHttpsSkipsTheRow() {
        let csv =
            "id,title,link\nA1,Example,http://shop.example.com/p/1\nA2,Example,https://10.0.0.1/p\nA3,Example,https://shop.example.com/p/3\n"
        let result = Self.translate(csv)
        #expect(result.products.map(\.itemID) == ["A3"] && result.invalidRows == 2)
    }

    @Test func problemsAreCapped() {
        let rows = (1...400).map { "A\($0),,https://shop.example.com/p/\($0)" }
        let result = Self.translate("id,title,link\n" + rows.joined(separator: "\n") + "\n")
        #expect(result.problems.count == FeedTranslator.maximumProblems + 1)
        #expect(result.invalidRows == 400)
    }
}
