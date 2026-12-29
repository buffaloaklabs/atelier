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
            "offers.currency": .spec(FieldSpec(constant: "USD")),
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

    /// A name and a maker hold nothing a terminal would obey, and one line each (decision 1980).
    @Test func aNamesControlCharactersAreDropped() throws {
        let feed = Self.feed(fields: ["maker": .column("maker")])
        let result = Self.translate(
            "id,title,link,maker\nA1,\"Example \u{1B}[2KSofa\r\n  $1\",https://shop.example.com/p/1,Example\u{9B}2J Co\n"
                + "A2,\u{1B},https://shop.example.com/p/2,\u{07}\n", feed: feed)
        let product = try #require(result.products.first)
        #expect(product.name == "Example [2KSofa $1" && product.maker == "Example 2J Co")
        // A name of nothing else is no name.
        #expect(result.products.count == 1 && result.invalidRows == 1)
        let twice = Self.translate(
            "id,title,link\nA\u{1B}1,One,https://shop.example.com/p/1\nA\u{1B}1,Two,https://shop.example.com/p/2\n")
        #expect(twice.problems.count == 1)
        #expect(twice.problems.allSatisfy { $0.unicodeScalars.allSatisfy { $0.value >= 32 } })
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

@Suite("FeedTranslator JSON and XML")
struct FeedTranslatorDocumentTests {
    static let fetched = Date(timeIntervalSince1970: 1_797_315_300)

    static func feed(_ format: PluginFeed.Format, rowPath: String?, fields: [String: FieldMapping]) -> PluginFeed {
        PluginFeed(
            url: "https://feeds.example.com/feed", format: format, defaultUnit: .in, fields: fields, rowPath: rowPath)
    }

    static func run(_ feed: PluginFeed, _ text: String, maxRecords: Int = 1_000) -> TranslationResult {
        FeedTranslator.translate(
            Data(text.utf8), feed: feed, source: "example-doc", fetchedAt: fetched, maxRecords: maxRecords,
            gate: URLGate(hosts: ["feeds.example.com", "img.example.com"]), redactor: SecretRedactor(secrets: []))
    }

    static let jsonFields: [String: FieldMapping] = [
        "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
        "maker": .column("brand.name"),
        "category": .spec(FieldSpec(column: "types")),
        "photos": .spec(FieldSpec(column: "images[*].url")),
        "offers.amount": .column("price.amount"), "offers.currency": .column("price.currency"),
        "dimensions.width": .column("size.w"), "deleted": .column("removed"),
    ]

    static let jsonText = """
        {"data": {"items": [
          {"id": "J1", "title": "Example Sofa", "link": "https://shop.example.com/p/1", "brand": {"name": "Example Maker"},
           "images": [{"url": "https://img.example.com/1.jpg"}, {"url": "https://img.example.com/2.jpg"}],
           "price": {"amount": "1899.00", "currency": "USD"}, "size": {"w": "84 in"}, "types": ["Furniture"]},
          {"id": "J2", "title": "Example Chair", "link": "https://shop.example.com/p/2", "size": {"w": 30}},
          {"id": "J3", "removed": true},
          {"id": "J4", "title": "No Link"}
        ]}}
        """

    @Test func aJSONFeedTranslatesByPath() {
        let result = Self.run(Self.feed(.json, rowPath: "data.items[*]", fields: Self.jsonFields), Self.jsonText)
        #expect(result.products.map(\.itemID) == ["J1", "J2"])
        #expect(result.deletes == ["J3"] && result.invalidRows == 1 && result.rows == 4 && result.reachedEnd)
        let sofa = result.products[0]
        #expect(sofa.maker == "Example Maker" && sofa.category == "Furniture")
        #expect(sofa.photos.map(\.url) == ["https://img.example.com/1.jpg", "https://img.example.com/2.jpg"])
        #expect(sofa.offers.first?.amount == "1899.00" && sofa.dimensions?.width == "84 in")
        #expect(result.products[1].dimensions?.width == "30 in")
        #expect(result.problems.contains { $0.hasPrefix("Record 4:") })
    }

    @Test func aRowPathWithoutTheStarReadsAnArrayToo() {
        let withStar = Self.run(Self.feed(.json, rowPath: "data.items[*]", fields: Self.jsonFields), Self.jsonText)
        let without = Self.run(Self.feed(.json, rowPath: "data.items", fields: Self.jsonFields), Self.jsonText)
        #expect(withStar.products == without.products)
    }

    @Test func aFeedReadToItsEndIsReached() {
        var accumulator = FeedTranslator.Accumulator(
            feed: Self.feed(.json, rowPath: "data.items", fields: Self.jsonFields), source: "example-doc",
            fetchedAt: Self.fetched, gate: URLGate(hosts: ["feeds.example.com"]), redactor: SecretRedactor(secrets: []))
        let page = accumulator.add(Data(Self.jsonText.utf8), maxRecords: 100)
        #expect(page == .init(records: 4, readToEnd: true))
        #expect(accumulator.finish(paginationEnded: true).reachedEnd)
        var cut = accumulator
        #expect(cut.finish(paginationEnded: false).reachedEnd == false)
    }

    @Test func aPathThatReachesNothingIsNotTheEnd() {
        let result = Self.run(Self.feed(.json, rowPath: "data.rows[*]", fields: Self.jsonFields), Self.jsonText)
        #expect(result.products.isEmpty && !result.reachedEnd)
        #expect(result.problems.contains { $0.contains("nothing at its rowPath") })
        let empty = Self.run(
            Self.feed(.json, rowPath: "data.items[*]", fields: Self.jsonFields), #"{"data":{"items":[]}}"#)
        #expect(empty.products.isEmpty && empty.reachedEnd)
    }

    @Test func aDocumentThatDoesNotReadIsAProblemNotAnEnd() {
        let result = Self.run(Self.feed(.json, rowPath: "a", fields: Self.jsonFields), "{nope")
        #expect(result.products.isEmpty && !result.reachedEnd && result.problems.count == 1)
    }

    @Test func anXMLFeedMakesTheSameProductsAsTheCSV() throws {
        let fields: [String: FieldMapping] = [
            "itemID": .column("@id"), "name": .column("title"), "pageURL": .column("link"),
            "photos": .spec(FieldSpec(column: "images.image")),
            "offers.amount": .column("price"), "offers.currency": .column("price.@currency"),
            "dimensions.width": .column("width"),
        ]
        let xml = """
            <?xml version="1.0"?>
            <catalog>
              <product id="X1"><title>Example Sofa</title><link>https://shop.example.com/p/1</link>
                <images><image>https://img.example.com/1.jpg</image><image>https://img.example.com/2.jpg</image></images>
                <price currency="USD">1899.00</price><width>84 in</width></product>
              <product id="X2"><title>Example Chair</title><link>https://shop.example.com/p/2</link>
                <images><image>https://img.example.com/3.jpg</image></images></product>
            </catalog>
            """
        let result = Self.run(Self.feed(.xml, rowPath: "catalog.product", fields: fields), xml)
        #expect(result.products.map(\.itemID) == ["X1", "X2"] && result.reachedEnd)
        #expect(result.products[0].photos.count == 2 && result.products[1].photos.count == 1)
        #expect(
            result.products[0].offers.first?.amount == "1899.00" && result.products[0].offers.first?.currency == "USD")
        #expect(result.products[0].dimensions?.width == "84 in")
        #expect(result.mappedPaths.contains("@id"))
    }

    @Test func aPatternAndAUnitWorkOnPaths() {
        let fields: [String: FieldMapping] = [
            "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
            "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) [A-Z]{3}$", group: 1)),
            "offers.currency": .spec(FieldSpec(constant: "USD")),
            "dimensions.height": .spec(FieldSpec(column: "h", unit: .cm)),
        ]
        let text = #"[{"id":"P1","title":"T","link":"https://shop.example.com/p","price":"12.50 USD","h":"80"}]"#
        let result = Self.run(Self.feed(.json, rowPath: "[*]", fields: fields), text)
        #expect(
            result.products.first?.offers.first?.amount == "12.50"
                && result.products.first?.dimensions?.height == "80 cm")
    }

    @Test func pagesShareTheirMaximumAndDropDuplicates() {
        let feed = Self.feed(.json, rowPath: "items", fields: Self.jsonFields)
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: "example-doc", fetchedAt: Self.fetched, gate: URLGate(hosts: ["feeds.example.com"]),
            redactor: SecretRedactor(secrets: []))
        func page(_ ids: [String]) -> Data {
            let rows = ids.map { #"{"id":"\#($0)","title":"T","link":"https://shop.example.com/\#($0)"}"# }
            return Data(#"{"items":[\#(rows.joined(separator: ","))]}"#.utf8)
        }
        accumulator.add(page(["A", "B"]), maxRecords: 3)
        accumulator.add(page(["B", "C", "D"]), maxRecords: 3)
        let result = accumulator.finish(paginationEnded: true)
        #expect(result.products.map(\.itemID) == ["A", "B", "C"] && result.stoppedAtMaximum && !result.reachedEnd)
        #expect(result.problems.contains { $0.contains("listed twice") })
    }

    @Test func aSitemapReadsItsLocsAsPageStubs() {
        let feed = PluginFeed(
            url: "https://feeds.example.com/sitemap.xml", format: .xml, pages: PluginPages(from: .sitemap, maxPages: 5))
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: "example-doc", fetchedAt: Self.fetched, gate: URLGate(hosts: ["feeds.example.com"]),
            redactor: SecretRedactor(secrets: []), pageMode: true)
        accumulator.add(
            Data(
                """
                <urlset><url><loc>https://shop.example.com/p/1</loc></url><url><loc>https://shop.example.com/p/2</loc></url></urlset>
                """.utf8), maxRecords: 10)
        let result = accumulator.finish(paginationEnded: true)
        #expect(result.products.map(\.pageURL) == ["https://shop.example.com/p/1", "https://shop.example.com/p/2"])
        #expect(result.products.allSatisfy { $0.itemID.isEmpty && $0.name.isEmpty })
    }
}

@Suite("FeedTranslator affiliate links")
struct FeedTranslatorAffiliateTests {
    @Test func anAffiliateLinkIsCarriedSeparatelyFromThePageLink() {
        let fields: [String: FieldMapping] = [
            "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
            "affiliateURL": .column("track.url"),
        ]
        let text = """
            [{"id":"A","title":"T","link":"https://shop.example.com/a","track":{"url":"https://track.example.com/c/a"}},
             {"id":"B","title":"T","link":"https://shop.example.com/b","track":{"url":"http://127.0.0.1/x"}},
             {"id":"C","title":"T","link":"https://shop.example.com/c","track":{"url":"http://track.example.com/c"}},
             {"id":"D","title":"T","link":"https://shop.example.com/d"}]
            """
        let result = FeedTranslatorDocumentTests.run(
            FeedTranslatorDocumentTests.feed(.json, rowPath: "[*]", fields: fields), text)
        #expect(result.products.map(\.affiliateURL) == ["https://track.example.com/c/a", nil, nil, nil])
        #expect(result.products.map(\.pageURL).first == "https://shop.example.com/a")
        #expect(result.problems.filter { $0.contains("affiliate link") }.count == 2)
        let record = FeedRecord(result.products[0])
        #expect(
            record.affiliateURL == "https://track.example.com/c/a" && record.pageURL == "https://shop.example.com/a")
        var odd = result.products[0]
        for text in ["javascript:alert(1)", "http://track.example.com/c"] {
            odd.affiliateURL = text
            #expect(FeedRecord(odd).affiliateURL == nil, "\(text)")
        }
    }

    @Test func aCatalogLineRoundTripsAnAffiliateLink() throws {
        let product = CatalogProduct(
            source: "example-feed", itemID: "A", name: "T", pageURL: "https://shop.example.com/a",
            affiliateURL: "https://track.example.com/c/a")
        let data = try ContractCoding.encoder.encode(CatalogLine.product(product))
        #expect(String(decoding: data, as: UTF8.self).contains("\"affiliateURL\""))
        #expect(try ContractCoding.decoder.decode(CatalogLine.self, from: data) == .product(product))
    }
}

/// An `itemID` joined from several columns or paths (decision 1009): two merchants of one network may repeat an `id`.
@Suite("FeedTranslator joined item IDs")
struct FeedTranslatorJoinTests {
    static let joined = FieldMapping.spec(FieldSpec(columns: ["adId", "id"], join: ":"))

    static func feed(_ format: PluginFeed.Format, rowPath: String? = nil) -> PluginFeed {
        PluginFeed(
            url: "https://feeds.example.com/feed", format: format,
            fields: ["itemID": joined, "name": .column("title"), "pageURL": .column("link")], rowPath: rowPath)
    }

    static func run(_ feed: PluginFeed, _ text: String) -> TranslationResult {
        FeedTranslator.translate(
            Data(text.utf8), feed: feed, source: "example-network", fetchedAt: FeedTranslatorTests.fetched,
            maxRecords: 100, gate: URLGate(hosts: ["feeds.example.com"]), redactor: SecretRedactor(secrets: []))
    }

    /// What every format below holds: two merchants sharing `id` 7, then rows missing each part, one with a blank part.
    static func check(_ result: TranslationResult, _ format: PluginFeed.Format) {
        #expect(result.products.map(\.itemID) == ["101:7", "202:7"], "\(format)")
        #expect(result.products.map(\.name) == ["Example Sofa", "Example Chair"], "\(format)")
        #expect(result.invalidRows == 3 && !result.problems.contains { $0.contains("listed twice") }, "\(format)")
        #expect(result.problems.filter { $0.contains("no item ID") }.count == 3, "\(format) \(result.problems)")
    }

    static let rows = [
        ("101", "7", "Example Sofa"), ("202", "7", "Example Chair"), ("", "8", "Example Lamp"),
        ("303", "", "Example Rug"), ("  ", "9", "Example Bench"),
    ]

    @Test func aCSVJoinsItsColumns() {
        var text = "adId,id,title,link\n"
        for (index, row) in Self.rows.enumerated() {
            text += "\(row.0),\(row.1),\(row.2),https://shop.example.com/p/\(index)\n"
        }
        Self.check(Self.run(Self.feed(.csv), text), .csv)
    }

    @Test func aTSVJoinsItsColumns() {
        var text = "adId\tid\ttitle\tlink\n"
        for (index, row) in Self.rows.enumerated() {
            text += "\(row.0)\t\(row.1)\t\(row.2)\thttps://shop.example.com/p/\(index)\n"
        }
        Self.check(Self.run(Self.feed(.tsv), text), .tsv)
    }

    @Test func aJSONFeedJoinsItsPathsAndAMissingKeyIsAMissingPart() {
        let text = """
            [{"adId": 101, "id": "7", "title": "Example Sofa", "link": "https://shop.example.com/p/0"},
             {"adId": "202", "id": 7, "title": "Example Chair", "link": "https://shop.example.com/p/1"},
             {"id": "8", "title": "Example Lamp", "link": "https://shop.example.com/p/2"},
             {"adId": "303", "id": null, "title": "Example Rug", "link": "https://shop.example.com/p/3"},
             {"adId": "  ", "id": "9", "title": "Example Bench", "link": "https://shop.example.com/p/4"}]
            """
        Self.check(Self.run(Self.feed(.json, rowPath: "[*]"), text), .json)
    }

    @Test func anXMLFeedJoinsAnAttributeAndAnElement() {
        let feed = PluginFeed(
            url: "https://feeds.example.com/feed", format: .xml,
            fields: [
                "itemID": .spec(FieldSpec(columns: ["@adId", "id"], join: ":")), "name": .column("title"),
                "pageURL": .column("link"),
            ], rowPath: "catalog.product")
        var text = "<?xml version=\"1.0\"?>\n<catalog>\n"
        for (index, row) in Self.rows.enumerated() {
            let attribute = row.0.isEmpty ? "" : " adId=\"\(row.0)\""
            text += "<product\(attribute)><id>\(row.1)</id><title>\(row.2)</title>"
            text += "<link>https://shop.example.com/p/\(index)</link></product>\n"
        }
        text += "</catalog>\n"
        Self.check(Self.run(feed, text), .xml)
    }

    /// A part with several values is never guessed: the row is skipped and the path named (decision 1009). A CSV or
    /// TSV cell is one value, so this applies to JSON and XML.
    static func checkSeveral(_ result: TranslationResult, path: String, _ format: PluginFeed.Format) {
        #expect(result.products.map(\.itemID) == ["101:7"], "\(format)")
        #expect(result.invalidRows == 1, "\(format)")
        let named = result.problems.filter { $0.contains("part \(path) holds 2 values") }
        #expect(named.count == 1 && named[0].hasPrefix("Record 2:"), "\(format) \(result.problems)")
    }

    @Test func aJSONPartWithSeveralValuesSkipsTheRow() {
        let text = """
            [{"adId": "101", "id": "7", "title": "Example Sofa", "link": "https://shop.example.com/p/0"},
             {"adId": ["202", "203"], "id": "8", "title": "Example Chair", "link": "https://shop.example.com/p/1"}]
            """
        Self.checkSeveral(Self.run(Self.feed(.json, rowPath: "[*]"), text), path: "adId", .json)
    }

    @Test func anXMLPartWithSeveralValuesSkipsTheRow() {
        let feed = PluginFeed(
            url: "https://feeds.example.com/feed", format: .xml,
            fields: [
                "itemID": .spec(FieldSpec(columns: ["@adId", "id"], join: ":")), "name": .column("title"),
                "pageURL": .column("link"),
            ], rowPath: "catalog.product")
        let text = """
            <?xml version="1.0"?>
            <catalog>
            <product adId="101"><id>7</id><title>Example Sofa</title><link>https://shop.example.com/p/0</link></product>
            <product adId="202"><id>8</id><id>9</id><title>Example Chair</title><link>https://shop.example.com/p/1</link></product>
            </catalog>
            """
        Self.checkSeveral(Self.run(feed, text), path: "id", .xml)
    }

    @Test func aBlankValueBesideOneValueIsStillOne() {
        let text = """
            [{"adId": ["", "101"], "id": "7", "title": "Example Sofa", "link": "https://shop.example.com/p/0"}]
            """
        #expect(Self.run(Self.feed(.json, rowPath: "[*]"), text).products.map(\.itemID) == ["101:7"])
    }

    @Test func aDeleteIsOfTheJoinedID() {
        var feed = Self.feed(.csv)
        feed.fields["deleted"] = .column("gone")
        let text = "adId,id,title,link,gone\n101,7,,,true\n202,7,Example Chair,https://shop.example.com/p/1,\n"
        let result = Self.run(feed, text)
        #expect(result.deletes == ["101:7"] && result.products.map(\.itemID) == ["202:7"])
    }
}

/// An address built from a `template` (decision 1100): a feed that gives only a handle still has page links.
@Suite("FeedTranslator templates")
struct FeedTranslatorTemplateTests {
    static func feed(
        _ format: PluginFeed.Format, page: FieldSpec, photos: FieldMapping? = nil, rowPath: String? = nil
    ) -> PluginFeed {
        var fields: [String: FieldMapping] = [
            "itemID": .column("id"), "name": .column("title"), "pageURL": .spec(page),
        ]
        fields["photos"] = photos
        return PluginFeed(
            url: "https://shop.example.com/products.json", format: format, fields: fields, rowPath: rowPath)
    }

    static func run(_ feed: PluginFeed, _ text: String) -> TranslationResult {
        FeedTranslator.translate(
            Data(text.utf8), feed: feed, source: "example-shop", fetchedAt: FeedTranslatorTests.fetched,
            maxRecords: 100, gate: URLGate(hosts: ["shop.example.com", "cdn.example.com"]),
            redactor: SecretRedactor(secrets: []))
    }

    static let page = FieldSpec(template: "https://shop.example.com/products/{handle}")

    @Test func aCSVFillsItsTemplateFromAColumn() {
        let text = "id,title,handle\n1,Example Sofa,example-sofa\n2,Example Chair, example chair/2 \n3,Example Lamp,\n"
        let result = Self.run(Self.feed(.csv, page: Self.page), text)
        #expect(
            result.products.map(\.pageURL) == [
                "https://shop.example.com/products/example-sofa",
                "https://shop.example.com/products/example%20chair%2F2",
            ])
        #expect(result.invalidRows == 1 && result.problems.contains { $0.contains("no item ID, name or page link") })
        #expect(result.unmappedColumns.isEmpty, "\(result.unmappedColumns)")
    }

    @Test func aJSONFeedFillsPathsAndAPhotoTemplate() {
        let feed = Self.feed(
            .json, page: FieldSpec(template: "https://shop.example.com/{vendor.slug}/products/{handle}"),
            photos: .spec(FieldSpec(template: "https://cdn.example.com/images/{images[0].key}.jpg")),
            rowPath: "products")
        let text = """
            {"products": [
              {"id": 1, "title": "Example Sofa", "handle": "example-sofa", "vendor": {"slug": "maker"},
               "images": [{"key": "s-1"}]},
              {"id": 2, "title": "Example Chair", "handle": "example-chair", "vendor": {"slug": "maker"}}
            ]}
            """
        let result = Self.run(feed, text)
        #expect(
            result.products.map(\.pageURL) == [
                "https://shop.example.com/maker/products/example-sofa",
                "https://shop.example.com/maker/products/example-chair",
            ])
        #expect(result.products.map(\.photos.count) == [1, 0])
        #expect(result.products.first?.photos.first?.url == "https://cdn.example.com/images/s-1.jpg")
    }

    @Test func aPlaceholderWithSeveralValuesLeavesTheFieldOutAndIsNamed() {
        let feed = Self.feed(.json, page: Self.page, rowPath: "products")
        let text = """
            {"products": [
              {"id": 1, "title": "Example Sofa", "handle": "example-sofa"},
              {"id": 2, "title": "Example Chair", "handle": ["a", "b"]},
              {"id": 3, "title": "Example Lamp", "handle": ["", "example-lamp"]}
            ]}
            """
        let result = Self.run(feed, text)
        #expect(result.products.map(\.itemID) == ["1", "3"] && result.invalidRows == 1)
        let named = result.problems.filter { $0.contains("placeholder handle holds 2 values") }
        #expect(named.count == 1 && named[0].hasPrefix("Record 2:"), "\(result.problems)")
    }

    @Test func aPatternAppliesToTheFilledValueAndTheLinkIsStillGated() {
        let feed = Self.feed(
            .csv,
            page: FieldSpec(template: "https://shop.example.com/products/{handle}", pattern: "^(.+/products/[a-z-]+)$"))
        let result = Self.run(feed, "id,title,handle\n1,Example Sofa,example-sofa\n2,Example Chair,Chair 2\n")
        #expect(result.products.map(\.itemID) == ["1"])
        #expect(result.problems.contains { $0.contains("does not match its pattern") })
    }
}
