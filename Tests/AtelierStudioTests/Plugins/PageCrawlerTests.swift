import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

enum PageFixtures {
    static func html(_ json: String...) -> String {
        "<html><head><title>x</title>"
            + json.map { "<script type=\"application/ld+json\">\($0)</script>" }.joined()
            + "<script>var a = 1;</script></head><body><p>Hello</p></body></html>"
    }

    static let sofa = """
        {"@context":"https://schema.org","@type":"Product","name":"Example  Page Sofa","sku":"PG-1",
         "mpn":"HS-84","gtin13":"4006381333931","brand":{"@type":"Brand","name":"Example Maker"},
         "description":"A made-up sofa.","category":"Furniture > Sofas",
         "width":{"@type":"QuantitativeValue","value":84,"unitCode":"INH"},
         "depth":"37 in","height":"34 in",
         "image":["https://img.example.com/pg1.jpg","https://elsewhere.example.org/x.jpg","/local.jpg"],
         "offers":{"@type":"Offer","price":"1899.00","priceCurrency":"USD"}}
        """

    static let group = """
        {"@context":"https://schema.org","@graph":[{"@type":"Organization","name":"Example Shop"},
         {"@type":"ProductGroup","name":"Example Page Chair","productGroupID":"PG-2",
          "hasVariant":[{"@type":"Product","name":"Oat","offers":{"price":"500","priceCurrency":"USD"}},
                        {"@type":"Product","name":"Slate","offers":{"price":"450.50","priceCurrency":"USD"}}]}]}
        """

    static func sitemap(_ urls: [String]) -> String {
        "<?xml version=\"1.0\"?><urlset xmlns=\"http://www.sitemaps.org/schemas/sitemap/0.9\">"
            + urls.map { "<url><loc>\($0)</loc></url>" }.joined() + "</urlset>"
    }
}

@Suite("JSON-LD pages")
struct PageReadingTests {
    static let gate = URLGate(hosts: ["shop.example.com", "img.example.com"])
    static let fetched = Date(timeIntervalSince1970: 1_797_315_300)

    static func read(_ html: String, _ address: String = "https://shop.example.com/p/sofa") -> PageProductReader.Reading
    {
        PageProductReader.read(
            html: html, pageURL: URL(string: address)!, source: "example-pages", fetchedAt: fetched, gate: gate)
    }

    @Test func blocksAreFoundWhateverTheQuotingAndCase() {
        let html = """
            <SCRIPT TYPE='application/ld+json'>{"a":1}</SCRIPT><script type=text/javascript>var x;</script>
            <script id=x type="application/ld+json" >[{"b":2}]</script><script type="application/json">{}</script>
            """
        #expect(JSONLDExtractor.blocks(in: html) == [#"{"a":1}"#, #"[{"b":2}]"#])
        #expect(JSONLDExtractor.blocks(in: "<script type=\"application/ld+json\">never closed").isEmpty)
        let many = String(repeating: "<script type=\"application/ld+json\">{}</script>", count: 30)
        #expect(JSONLDExtractor.blocks(in: many).count == JSONLDExtractor.maximumBlocks)
    }

    @Test func aProductIsReadLikeAListingIsRead() throws {
        guard case .product(let product) = Self.read(PageFixtures.html(PageFixtures.sofa)) else {
            Issue.record("no product")
            return
        }
        #expect(product.name == "Example Page Sofa" && product.itemID == "PG-1" && product.maker == "Example Maker")
        #expect(product.pageURL == "https://shop.example.com/p/sofa" && product.category == "Furniture > Sofas")
        #expect(product.identifiers.contains(CatalogIdentifier(kind: .gtin, value: "4006381333931")))
        #expect(product.identifiers.contains(CatalogIdentifier(kind: .mpn, value: "HS-84")))
        #expect(product.offers.first?.amount == "1899" && product.offers.first?.currency == "USD")
        let dimensions = try #require(product.dimensions)
        #expect(
            [dimensions.width, dimensions.depth, dimensions.height] == ["2.1336 m", "0.9398 m", "0.8636 m"],
            "\(dimensions)")
        // A photo on an undeclared host is dropped, and a relative one is resolved against the page.
        #expect(product.photos.map(\.url) == ["https://img.example.com/pg1.jpg", "https://shop.example.com/local.jpg"])
    }

    @Test func theTypeAttributeIsMatchedByItsWholeName() {
        let html = """
            <script data-type="application/ld+json">{"a":1}</script>
            <script itemtype="application/ld+json">{"b":2}</script>
            <script data-x="y" type = 'application/ld+json' async>{"c":3}</script>
            <script type="text/javascript" data-type="application/ld+json">{"d":4}</script>
            """
        #expect(JSONLDExtractor.blocks(in: html) == [#"{"c":3}"#])
    }

    @Test func aProductGroupIsReadWhenThereIsNoProduct() throws {
        guard case .product(let product) = Self.read(PageFixtures.html(PageFixtures.group)) else {
            Issue.record("no product")
            return
        }
        #expect(product.name == "Example Page Chair" && product.itemID == "https://shop.example.com/p/sofa")
        #expect(product.offers.first?.amount == "450.5")
    }

    @Test func aPageWithoutAProductSaysSo() {
        for html in [
            "<html></html>", PageFixtures.html(#"{"@type":"Organization","name":"X"}"#), PageFixtures.html("{bad"),
        ] {
            guard case .none = Self.read(html) else {
                Issue.record("read a product from \(html.prefix(40))")
                continue
            }
        }
    }

    @Test func theFeedsFieldsWinOverThePages() throws {
        guard case .product(let page) = Self.read(PageFixtures.html(PageFixtures.sofa)) else { return }
        var stub = CatalogProduct(
            source: "example-pages", itemID: "", name: "", pageURL: "https://shop.example.com/p/sofa",
            maker: "Feed Maker", dimensions: FeedDimensionsText(width: "80 in"))
        stub.identifiers = [CatalogIdentifier(kind: .sku, value: "FEED-SKU")]
        let merged = PageProductReader.merged(feed: stub, page: page)
        #expect(merged.maker == "Feed Maker" && merged.name == "Example Page Sofa" && merged.itemID == "PG-1")
        #expect(merged.dimensions?.width == "80 in" && merged.dimensions?.depth == "0.9398 m")
        #expect(merged.identifiers.contains(CatalogIdentifier(kind: .sku, value: "FEED-SKU")))
        #expect(!merged.identifiers.contains(CatalogIdentifier(kind: .sku, value: "PG-1")))
    }

    /// A page of one record or offer for each variant gives the one its address names (decision 2021).
    @Test func theVariantAPagesAddressNamesIsRead() {
        func record(_ number: Int, _ price: Int) -> String {
            """
            <script type="application/ld+json">{"@type":"Product","name":"Example Bed \(number)","sku":"BED-\(number)",
            "url":"https://shop.example.com/p/bed?variant=\(number)",
            "offers":{"@type":"Offer","price":\(price),"priceCurrency":"USD"}}</script>
            """
        }
        let address = "https://shop.example.com/p/bed?variant=202"
        guard case .product(let records) = Self.read(record(201, 499) + record(202, 1299), address) else {
            Issue.record("no product was read")
            return
        }
        #expect(records.itemID == "BED-202")
        #expect(records.offers.first?.amount.hasPrefix("1299") == true)
        let offers = """
            <script type="application/ld+json">{"@type":"Product","name":"Example Bed","sku":"BED","offers":[
            {"@type":"Offer","url":"https://shop.example.com/p/bed?variant=201","price":499,"priceCurrency":"USD"},
            {"@type":"Offer","url":"https://shop.example.com/p/bed?variant=202","price":1299,"priceCurrency":"USD"}]}
            </script>
            """
        guard case .product(let offered) = Self.read(offers, address) else {
            Issue.record("no product was read")
            return
        }
        #expect(offered.itemID == "BED")
        #expect(offered.offers.first?.amount.hasPrefix("1299") == true)
    }
}

@Suite("RobotsRules")
struct RobotsRulesTests {
    @Test func theStarGroupAppliesAndTheLongestRuleWins() {
        let rules = RobotsRules(
            parsing: """
                User-agent: otherbot
                Disallow: /

                User-agent: *
                Disallow: /cart
                Disallow: /p/private/
                Allow: /p/private/open
                Disallow: /*.pdf$
                """)
        #expect(rules.allows("/p/sofa"))
        #expect(!rules.allows("/cart/1"))
        #expect(!rules.allows("/p/private/x") && rules.allows("/p/private/open/1"))
        #expect(!rules.allows("/files/a.pdf") && rules.allows("/files/a.pdf.html"))
    }

    @Test func anEmptyDisallowEndsItsGroupAndALaterGroupStillApplies() {
        let rules = RobotsRules(
            parsing: """
                User-agent: *
                Disallow:

                User-agent: badbot
                Disallow: /
                """)
        #expect(rules.allows("/anything"))
        let ordered = RobotsRules(parsing: "User-agent: badbot\nDisallow: /\n\nUser-agent: *\nDisallow:\n")
        #expect(ordered.allows("/anything"))
    }

    @Test func aRuleWithoutAStarMatchesTheWholePathOnlyWhenAnchored() {
        let rules = RobotsRules(parsing: "User-agent: *\nDisallow: /cart$\nDisallow: /a*b$")
        #expect(!rules.allows("/cart") && rules.allows("/cart/1") && rules.allows("/xcart") && rules.allows("/mycart"))
        #expect(!rules.allows("/a-b") && rules.allows("/a-b-c"))
    }

    @Test func noRulesAndEmptyDisallowAllowEverything() {
        #expect(RobotsRules(parsing: "").allows("/x") && RobotsRules.allowAll.allows("/x"))
        #expect(RobotsRules(parsing: "User-agent: *\nDisallow:\n").allows("/x"))
        #expect(!RobotsRules.refuseAll.allows("/x"))
        #expect(!RobotsRules(parsing: "User-agent: a\nUser-agent: *\nDisallow: /\n# c").allows("/x"))
    }

    /// Two spellings of one path are one path (RFC 9309, 2.2.2; decision 1591).
    @Test(arguments: [
        ("/caf\u{E9}/", "https://shop.example.com/caf%C3%A9/x", false),
        ("/caf%c3%a9/", "https://shop.example.com/caf%C3%A9/x", false),
        ("/%7Emade/", "https://shop.example.com/~made/x", false),
        ("/~made/", "https://shop.example.com/%7Emade/x", false),
        ("/private/", "https://shop.example.com/p/../private/x", false),
        ("/private/", "https://shop.example.com/p/%2E%2E/private/x", false),
        ("/private/", "https://shop.example.com/./private/x", false),
        ("/a%2Fb", "https://shop.example.com/a%2fb", false),
        ("/a%2Fb", "https://shop.example.com/a/b", true),
        ("/x%2Ay", "https://shop.example.com/x*y", false),
        ("/x%2Ay", "https://shop.example.com/x-and-y", true),
        ("/*.json$", "https://shop.example.com/p/a.json", false),
        ("/*.json$", "https://shop.example.com/p/a.json?v=1", true),
        ("/private/", "https://shop.example.com/p?next=/../private/", true),
    ]) func aPathIsMatchedHoweverItIsEscaped(rule: String, address: String, allowed: Bool) throws {
        let rules = RobotsRules(parsing: "User-agent: *\nDisallow: \(rule)\n")
        let url = try #require(URL(string: address))
        #expect(rules.allows(RobotsRules.path(of: url)) == allowed)
    }
}

@Suite("PageCrawler")
struct PageCrawlerTests {
    static let sitemapURL = "https://feeds.example.com/sitemap.xml"
    static func page(_ name: String) -> String { "https://shop.example.com/p/\(name)" }

    static func manifest(
        _ from: PluginPages.Source = .sitemap, maxPages: Int = 50, _ edit: (inout PluginManifest) -> Void = { _ in }
    ) -> PluginManifest {
        PluginManifestValidatorTests.manifest {
            $0.id = "example-feed"
            $0.terms.automatedAccess = .allowed
            $0.network.hosts = ["feeds.example.com", "shop.example.com", "img.example.com"]
            $0.network.maxRecords = 100
            $0.network.requestsPerSecond = 10
            $0.feed?.url = sitemapURL
            $0.feed?.format = .xml
            $0.feed?.headers = ["Authorization": "Bearer {feedToken}"]
            $0.feed?.fields = [:]
            $0.feed?.pages = PluginPages(from: from, maxPages: maxPages)
            edit(&$0)
        }
    }

    static func stubs(_ extra: [String: StandInTransport.Stub] = [:], urls: [String]? = nil) -> StandInTransport {
        var table: [String: StandInTransport.Stub] = [
            sitemapURL: .body(
                Data(PageFixtures.sitemap(urls ?? [page("sofa"), page("chair"), page("category")]).utf8)),
            "https://shop.example.com/robots.txt": .body(Data(), status: 404),
            page("sofa"): .body(Data(PageFixtures.html(PageFixtures.sofa).utf8)),
            page("chair"): .body(Data(PageFixtures.html(PageFixtures.group).utf8)),
            page("category"): .body(Data("<html><body>Sofas</body></html>".utf8)),
        ]
        for (key, value) in extra { table[key] = value }
        return StandInTransport(table)
    }

    @Test func aSitemapIsCrawledAndANonProductPageIsSkipped() async throws {
        let transport = Self.stubs()
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 2 && summary.complete && summary.requests == 5)
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        #expect(read.products.map(\.itemID) == ["PG-1", "https://shop.example.com/p/chair"])
        #expect(read.header?.complete == true)
        let requests = transport.requests
        #expect(requests[0].headers["Authorization"] == "Bearer \(PluginRunnerTests.secret)")
        #expect(requests.dropFirst().allSatisfy { $0.headers.isEmpty && $0.method == "GET" })
        #expect(requests.map(\.url.absoluteString).contains("https://shop.example.com/robots.txt"))
        #expect(summary.problems.contains { $0.contains("no product record") })
    }

    @Test func aSitemapIndexIsReadOneLevelDeep() async throws {
        let index =
            "<sitemapindex><sitemap><loc>https://feeds.example.com/s1.xml</loc></sitemap>"
            + "<sitemap><loc>https://feeds.example.com/s2.xml</loc></sitemap></sitemapindex>"
        let transport = Self.stubs(
            [
                Self.sitemapURL: .body(Data(index.utf8)),
                "https://feeds.example.com/s1.xml": .body(Data(PageFixtures.sitemap([Self.page("sofa")]).utf8)),
                "https://feeds.example.com/s2.xml": .body(Data(PageFixtures.sitemap([Self.page("chair")]).utf8)),
            ])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 2 && summary.complete)
    }

    @Test func aFeedListsPagesAndItsFieldsWin() async throws {
        let feedJSON = """
            {"items":[{"link":"https://shop.example.com/p/sofa","maker":"Feed Maker"},
                      {"link":"https://shop.example.com/p/chair"}]}
            """
        let transport = Self.stubs(["https://feeds.example.com/list.json": .body(Data(feedJSON.utf8))])
        let manifest = Self.manifest(.feed) {
            $0.feed?.url = "https://feeds.example.com/list.json"
            $0.feed?.format = .json
            $0.feed?.rowPath = "items"
            $0.feed?.fields = ["pageURL": .column("link"), "maker": .column("maker")]
        }
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: manifest)
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        #expect(summary.complete && read.products.map(\.maker) == ["Feed Maker", nil])
    }

    /// A `robots.txt` saved with a byte order mark is read as one without it, not as allowing everything (decision 1975).
    @Test func aByteOrderMarkBeforeTheFirstRobotsLineIsDropped() throws {
        let rules = RobotsRules(parsing: "\u{FEFF}User-agent: *\nDisallow: /products/\n")
        #expect(!rules.allows("/products/x"))
        #expect(rules.allows("/about"))
        let bytes = Data([0xEF, 0xBB, 0xBF]) + Data("User-agent: *\r\nDisallow: /products/\r\n".utf8)
        #expect(try #require(RobotsRules.reading(status: 200, body: bytes)).allows("/products/x") == false)
        #expect(RobotsRules(parsing: "\u{FEFF}").allows("/products/x"))
    }

    @Test func robotsCanForbidAPage() async throws {
        let robots = "User-agent: *\nDisallow: /p/chair\n"
        let rig = try PluginRunnerTests.Rig(
            transport: Self.stubs(["https://shop.example.com/robots.txt": .body(Data(robots.utf8))]),
            manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 1)
        #expect(!rig.transport.requests.map(\.url.absoluteString).contains(Self.page("chair")))
        #expect(summary.problems.contains { $0.contains("robots.txt does not allow") })
    }

    @Test func aRobotsFileThatFailsRefusesTheHost() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: Self.stubs(["https://shop.example.com/robots.txt": .body(Data(), status: 503)]),
            manifest: Self.manifest())
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.runner().run("example-feed") }
        #expect(!rig.transport.requests.map(\.url.absoluteString).contains(Self.page("sofa")))
    }

    @Test func aPageOnAnUndeclaredHostIsNeverRequested() async throws {
        let rig = try PluginRunnerTests.Rig(
            transport: Self.stubs(urls: [Self.page("sofa"), "https://evil.example.org/p/x"]), manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 1)
        #expect(!rig.transport.requests.contains { $0.url.host == "evil.example.org" })
    }

    @Test func maxPagesCutsTheCrawlIncomplete() async throws {
        let rig = try PluginRunnerTests.Rig(transport: Self.stubs(), manifest: Self.manifest(maxPages: 3))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        // The sitemap is the feed's own request; robots.txt and two pages are the crawl's three.
        #expect(!summary.complete && summary.requests == 4 && summary.products == 2)
    }

    @Test func aCrawlWhoseUnreadablePagesAreMostIsIncomplete() async throws {
        let transport = Self.stubs(
            [
                Self.page("chair"): .body(Data(), status: 500),
                Self.page("category"): .failure(.unreachable("down")),
            ])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 1 && !summary.complete)
    }

    @Test func aPartialCrawlDropsNothingTheLastCompleteOneListed() async throws {
        let transport = Self.stubs()
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        #expect(first.products == 2 && first.complete)
        rig.clock.advance(60)
        transport.stub(Self.page("chair"), .body(Data(), status: 500))
        transport.stub(Self.page("sofa"), .failure(.timedOut))
        transport.stub(
            Self.sitemapURL,
            .body(Data(PageFixtures.sitemap([Self.page("sofa"), Self.page("chair"), Self.page("extra")]).utf8)))
        transport.stub(
            Self.page("extra"),
            .body(Data(PageFixtures.html(PageFixtures.sofa.replacingOccurrences(of: "PG-1", with: "PG-3")).utf8)))
        let second = try await rig.runner().run("example-feed")
        #expect(!second.complete && second.products == 3 && second.removed == 0)
    }

    @Test func aLimitStopsTheCrawl() async throws {
        let rig = try PluginRunnerTests.Rig(transport: Self.stubs(), manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed", limit: 1)
        #expect(summary.products == 1 && !summary.complete)
        #expect(!rig.transport.requests.map(\.url.absoluteString).contains(Self.page("category")))
    }

    @Test func theOwnersTighteningBelowAllowedRefusesTheCrawl() async throws {
        let transport = Self.stubs()
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        try rig.plugins.updateTrust {
            $0.plugins["example-feed"]?.tightenings = TermsTightenings(automatedAccess: .feed)
        }
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("a tightened plugin crawled")
        } catch {
            guard case .termsForbid = error else {
                Issue.record("wrong error \(error)")
                return
            }
        }
        #expect(transport.requests.isEmpty)
    }

    @Test(arguments: [
        StandInTransport.Stub.body(Data(), status: 429), .body(Data(), status: 500), .failure(.timedOut),
        .failure(.unreachable("down")),
    ]) func anyPageThatCannotBeReadMakesTheCrawlIncomplete(_ failure: StandInTransport.Stub) async throws {
        let urls = (1...6).map { Self.page("ok\($0)") } + [Self.page("flaky")]
        var extra: [String: StandInTransport.Stub] = [Self.page("flaky"): failure]
        for index in 1...6 {
            extra[Self.page("ok\(index)")] = .body(
                Data(
                    PageFixtures.html(PageFixtures.sofa.replacingOccurrences(of: "PG-1", with: "PG-\(index + 10)")).utf8
                ))
        }
        let rig = try PluginRunnerTests.Rig(transport: Self.stubs(extra, urls: urls), manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 6 && !summary.complete)
    }

    @Test func aRobotsFileThatFailsOnOneHostMakesTheCrawlIncomplete() async throws {
        let transport = Self.stubs(
            [
                "https://img.example.com/robots.txt": .body(Data(), status: 503),
                "https://img.example.com/p/x": .body(Data(PageFixtures.html(PageFixtures.sofa).utf8)),
            ], urls: [Self.page("sofa"), "https://img.example.com/p/x"])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 1 && !summary.complete)
        #expect(!transport.requests.map(\.url.absoluteString).contains("https://img.example.com/p/x"))
    }

    @Test func aPageThatHadAProductAndNowHasNoneKeepsItAndMakesTheCrawlIncomplete() async throws {
        let transport = Self.stubs()
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        #expect(first.products == 2 && first.complete)
        rig.clock.advance(60)
        transport.stub(Self.page("chair"), .body(Data("<html><body>moved</body></html>".utf8)))
        let second = try await rig.runner().run("example-feed")
        #expect(!second.complete && second.products == 2)
        let ids = CatalogReader.read(try Data(contentsOf: second.file), expectedSource: "example-feed").products.map(
            \.itemID)
        #expect(ids.contains("https://shop.example.com/p/chair"))
        #expect(second.problems.contains { $0.contains("had a product") })
    }

    // MARK: Item IDs of variant pages (decision 2021)

    private static func variantPage(_ number: Int) -> String { page("bed?variant=\(number)") }

    /// A page of one record for each of two variants, as each variant's address answers.
    private static let variantRecords = [201: 499, 202: 1299].sorted { $0.key < $1.key }.map { number, price in
        """
        <script type="application/ld+json">{"@type":"Product","name":"Example Bed \(number)","sku":"BED-\(number)",
        "url":"\(variantPage(number))","offers":{"@type":"Offer","price":\(price),"priceCurrency":"USD"}}</script>
        """
    }.joined()

    private static func variantRig(_ numbers: [Int]) throws -> PluginRunnerTests.Rig {
        let pages = numbers.map { (variantPage($0), StandInTransport.Stub.body(Data(variantRecords.utf8))) }
        return try PluginRunnerTests.Rig(
            transport: stubs(Dictionary(uniqueKeysWithValues: pages), urls: numbers.map(variantPage)),
            manifest: manifest())
    }

    private static func products(_ summary: PluginRunSummary) throws -> [CatalogProduct] {
        CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed").products
    }

    /// Rewrites the snapshot as an earlier build wrote it, which read the page's first record at every address.
    private static func rewrite(_ summary: PluginRunSummary, giving ids: [String: String]) throws {
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        let earlier = read.products.compactMap { product -> CatalogProduct? in
            guard let id = ids[product.pageURL] else { return nil }
            var product = product
            product.itemID = id
            return product
        }
        try CatalogWriter.encode(header: try #require(read.header), products: earlier).write(to: summary.file)
    }

    @Test func aVariantsPageKeepsTheIDTheLastSnapshotGaveIt() async throws {
        let rig = try Self.variantRig([202])
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        #expect(try Self.products(first).map(\.itemID) == ["BED-202"])
        try Self.rewrite(first, giving: [Self.variantPage(202): "BED-201"])
        for _ in 0..<2 {
            rig.clock.advance(60)
            let next = try await rig.runner().run("example-feed")
            let product = try #require(try Self.products(next).first)
            #expect(next.complete && next.products == 1 && next.removed == 0)
            #expect(product.itemID == "BED-201" && product.name == "Example Bed 202")
            #expect(product.offers.first?.amount.hasPrefix("1299") == true)
        }
    }

    /// The variant whose own ID another's page keeps is listed under its address, in this run and the next.
    @Test func aVariantWhoseIDIsKeptElsewhereIsNotDropped() async throws {
        let rig = try Self.variantRig([202, 201])
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        try Self.rewrite(first, giving: [Self.variantPage(202): "BED-201"])
        for _ in 0..<2 {
            rig.clock.advance(60)
            let next = try await rig.runner().run("example-feed")
            #expect(next.complete)
            #expect(try Self.products(next).map(\.itemID) == ["BED-201", Self.variantPage(201)])
            #expect(try Self.products(next).map(\.name) == ["Example Bed 202", "Example Bed 201"])
        }
    }

    /// A crawl that ends early carries the stored ID of the page it did not reach, and the next one keeps it.
    @Test func aCrawlThatEndsEarlyCarriesTheStoredIDs() async throws {
        let rig = try Self.variantRig([201, 202])
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        try Self.rewrite(first, giving: [Self.variantPage(201): "BED-A", Self.variantPage(202): "BED-B"])
        rig.clock.advance(60)
        let cut = try await rig.runner().run("example-feed", limit: 1)
        #expect(!cut.complete && cut.removed == 0)
        #expect(Set(try Self.products(cut).map(\.itemID)) == ["BED-A", "BED-B"])
        rig.clock.advance(60)
        let whole = try await rig.runner().run("example-feed")
        #expect(whole.complete && whole.removed == 0)
        #expect(Set(try Self.products(whole).map(\.itemID)) == ["BED-A", "BED-B"])
    }

    @Test func aPageNeverSeenWithNoProductIsJustSkipped() async throws {
        let rig = try PluginRunnerTests.Rig(transport: Self.stubs(), manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.complete && summary.products == 2)
    }

    @Test func aGzippedSitemapIsRefusedWithAWord() async throws {
        let index = "<sitemapindex><sitemap><loc>https://feeds.example.com/s1.xml.gz</loc></sitemap></sitemapindex>"
        let transport = Self.stubs(
            [
                Self.sitemapURL: .body(Data(index.utf8)),
                "https://feeds.example.com/s1.xml.gz": .body(Data([0x1F, 0x8B, 0x08, 0, 0, 0])),
            ])
        let rig = try PluginRunnerTests.Rig(transport: transport, manifest: Self.manifest())
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.runner().run("example-feed") }
    }

    // MARK: Redirects and robots.txt (decision 1588)

    @Test func aRedirectToAPathRobotsForbidsIsNotFollowed() async throws {
        let hidden = "https://shop.example.com/private/chair"
        let rig = try PluginRunnerTests.Rig(
            transport: Self.stubs([
                "https://shop.example.com/robots.txt": .body(Data("User-agent: *\nDisallow: /private/\n".utf8)),
                Self.page("chair"): .body(Data(), status: 302, headers: ["Location": "/private/chair"]),
                hidden: .body(Data(PageFixtures.html(PageFixtures.group).utf8)),
            ]), manifest: Self.manifest())
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!rig.transport.requests.map(\.url.absoluteString).contains(hidden))
        // Skipped as a page robots.txt forbids is, which leaves the crawl complete.
        #expect(summary.products == 1 && summary.complete, "\(summary.problems)")
        #expect(summary.problems.contains { $0.contains("robots.txt does not allow") })
    }

    @Test func aRedirectToAnotherHostReadsThatHostsRobotsFirst() async throws {
        let target = "https://img.example.com/p/chair"
        for (status, body, allowed) in [
            (200, "User-agent: *\nDisallow: /p/\n", false), (404, "", true), (503, "", false),
        ] {
            let rig = try PluginRunnerTests.Rig(
                transport: Self.stubs([
                    "https://img.example.com/robots.txt": .body(Data(body.utf8), status: status),
                    Self.page("chair"): .body(Data(), status: 301, headers: ["Location": target]),
                    target: .body(Data(PageFixtures.html(PageFixtures.group).utf8)),
                ]), manifest: Self.manifest())
            defer { rig.clean() }
            let summary = try await rig.runner().run("example-feed")
            let requested = rig.transport.requests.map(\.url.absoluteString)
            #expect(requested.contains("https://img.example.com/robots.txt"), "\(status)")
            #expect(requested.contains(target) == allowed, "\(status)")
            #expect(summary.products == (allowed ? 2 : 1), "\(status)")
            // A robots.txt that cannot be read leaves the page unread, so the crawl is incomplete.
            #expect(summary.complete == (status != 503), "\(status) \(summary.problems)")
        }
    }
}
