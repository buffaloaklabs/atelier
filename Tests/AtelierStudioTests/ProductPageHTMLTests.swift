import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A page read from its HTML alone (decision 2140), over the made-up listing pages, whose readings by the app's
/// WebKit loader are checked in beside them.
struct ProductPageHTMLTests {
    static let listings = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Fixtures/listings")

    static func page(_ html: String) -> ProductPage {
        ProductPageHTML.page(Data(html.utf8), address: "https://shop.example.com/p/1")
    }

    /// Every made-up page gives the size the app reads from it, options included, but the one whose size a script
    /// writes, which a plain request cannot see.
    @Test func readsTheSizesTheAppReads() throws {
        var compared = 0
        var sized = 0
        var differing: [String] = []
        for file in try FileManager.default.contentsOfDirectory(
            at: Self.listings.appending(path: "pages"), includingPropertiesForKeys: nil)
        {
            let name = file.lastPathComponent.replacingOccurrences(of: ".page.json", with: "")
            let html = Self.listings.appending(path: "\(name).html")
            guard FileManager.default.fileExists(atPath: html.path) else { continue }
            let loaded = try ProductPage.decoded(from: Data(contentsOf: file))
            let plain = ProductPageHTML.page(try Data(contentsOf: html), address: loaded.finalURL)
            for kind in [FurnitureKind.sofa, .rug] {
                let product = SuggestionMatcherTests.product("a", kind: kind, width: nil, depth: nil)
                let read = { (page: ProductPage) in
                    SuggestionPageSizeReading.record(
                        from: ListingParser.parse(page), product: product, readAt: Date(timeIntervalSince1970: 0))
                }
                compared += 1
                if read(loaded) != nil { sized += 1 }
                if read(loaded) != read(plain) { differing.append("\(name) as a \(kind.rawValue)") }
            }
        }
        #expect(differing.sorted() == ["script-rendered as a rug", "script-rendered as a sofa"])
        #expect(compared >= 40 && sized >= 10, "\(compared) compared, \(sized) with a size")
    }

    @Test func readsTextTitleAndCanonicalAddress() {
        let page = Self.page(
            """
            <!DOCTYPE html><html><head><TITLE>Made-Up &amp; Co. Bench</TITLE>
            <link href='https://shop.example.com/p/bench' rel="canonical"><style>p > a {}</style></head><body>
            <!-- <p>hidden 1 x 2 in</p> --><p data-note="a > b">Width:&nbsp;48&Prime; <b>D</b>epth &#189;</p>
            <script>var a = "<p>no</p>";</script><p>a < b</p><noscript><p>no</p></noscript>
            """)
        #expect(page.title == "Made-Up & Co. Bench")
        #expect(page.canonicalURL == "https://shop.example.com/p/bench")
        #expect(page.visibleText == "Width: 48″ Depth ½\na < b")
    }

    @Test func leavesOutTheSitesOwnFurniture() {
        let filler = String(repeating: "<p>Made-up words.</p>", count: 20)
        let page = Self.page(
            "<body class=\"cookie-ok\"><nav><p>10 x 20 in</p></nav><h2>Dimensions</h2><div>30\"W x 20\"D</div>"
                + "<h2>Care</h2>\(filler)<div role=\"dialog\"><div>40 x 50 in</div></div><footer>60 x 70 in</footer>")
        #expect(page.detailsText == "30\"W x 20\"D")
        for size in ["10 x 20", "40 x 50", "60 x 70"] { #expect(!page.visibleText.contains(size)) }
    }

    @Test func readsASizeFromThePagesData() {
        let page = Self.page(
            #"<h1>Bench</h1><script type="application/json">{"a":[{"k":"Dimensions (WxHxD)","v":"56.7 x 32.5 x 12.0 in"}]}</script>"#
        )
        #expect(page.detailsText == "Dimensions (WxHxD): 56.7 x 32.5 x 12.0 in")
    }

    @Test func readsAnotherCharacterSetAndABrokenPage() {
        let latin = ProductPageHTML.page(
            Data([0x3C, 0x70, 0x3E, 0xBD]), contentType: "text/html; charset=ISO-8859-1",
            address: "https://shop.example.com/p/1")
        #expect(latin.visibleText == "½")
        for html in ["", "<", "<p", "<!--", "</", "<script>", "<nav><nav><nav>", "<a b=\"", "&#xFFFFFF;<p>x"] {
            _ = Self.page(html)
        }
        #expect(Self.page("<nav><p>kept, since it never closes").visibleText == "kept, since it never closes")
    }

    static func size(_ html: String) -> [Double?] {
        let found = ProductPageHTML.listing(of: page("<h1>Made-Up Bench</h1>" + html)).dimensions
        return [found.width, found.depth, found.height].map { $0.map { ($0.value / 0.0254).rounded() } }
    }

    /// No other product's size, no box's, and none of several that nothing tells apart.
    @Test func aSizeIsReadOnlyWhenItIsTheProducts() {
        #expect(
            Self.size(
                "<h2>Dimensions</h2><p>84\"W x 36\"D</p><div>You may also like</div><div>Other 72\"W x 30\"D x 33\"H</div>"
            )
                == [84, 36, nil])
        #expect(
            Self.size("<details><summary>Shipping</summary><p>Box 1</p><p>40\"W x 20\"D x 8\"H</p></details>")
                == [nil, nil, nil])
        #expect(
            Self.size("<h2>Dimensions</h2><p>84\"W x 36\"D x 30\"H</p><p>Box 1</p><p>90\"W x 40\"D x 20\"H</p>")
                == [84, 36, 30])
        #expect(Self.size("<p>Twin: 40\"W x 80\"D</p><p>Queen: 62\"W x 85\"D</p>") == [nil, nil, nil])
        #expect(
            Self.size("<p>Chaise: 40\"W x 60\"D</p><p>Overall: 90\"W x 60\"D x 33\"H</p>") == [90, 60, 33])
        let record =
            #"<script type="application/ld+json">{"@type":"Product","name":"Bench","width":"50 in","depth":"20 in"}</script>"#
        #expect(Self.size(record + "<p>Twin: 40\"W x 80\"D</p><p>Queen: 62\"W x 85\"D</p>") == [50, 20, nil])
    }

    /// The variant the address names keeps its size, whether its record or its line gives it (decision 2140).
    @Test func theVariantTheAddressNamesKeepsItsSize() {
        func read(_ variants: String, _ text: String) -> [Double?] {
            let group =
                #"{"@type":"ProductGroup","name":"Made-Up Bed","url":"https://shop.example.com/p/1","hasVariant":[\#(variants)]}"#
            let html = #"<script type="application/ld+json">\#(group)</script><h1>Made-Up Bed</h1>\#(text)"#
            let page = ProductPageHTML.page(Data(html.utf8), address: "https://shop.example.com/p/1?variant=2")
            let found = ProductPageHTML.listing(of: page).dimensions
            return [found.width, found.depth].map { $0.map { ($0.value / 0.0254).rounded() } }
        }
        func variant(_ id: Int, _ name: String, _ size: String = "") -> String {
            #"{"@type":"Product","name":"Made-Up Bed - \#(name)","url":"https://shop.example.com/p/1?variant=\#(id)"\#(size)}"#
        }
        let text = "<p>Full: 72\"W x 80\"D</p><p>Queen: 84\"W x 85\"D</p>"
        let sized = [
            variant(1, "Full", #","width":"72 in","depth":"80 in""#),
            variant(2, "Queen", #","width":"84 in","depth":"85 in""#),
        ]
        #expect(read(sized.joined(separator: ","), text) == [84, 85])
        #expect(read([variant(1, "Full"), variant(2, "Queen")].joined(separator: ","), text) == [84, 85])
    }

    @Test func oneSizeInTwoUnitsIsOneSizeAndABoxEndsAtTheProductsOwn() {
        #expect(
            Self.size("<p>84\"W x 36\"D x 30\"H</p><p>213 cm W x 91 cm D x 76 cm H</p>") == [84, 36, 30])
        #expect(
            Self.size("<p>Box 1</p><p>40\"W x 20\"D x 8\"H</p><p>Overall: 84\"W x 36\"D x 30\"H</p>")
                == [84, 36, 30])
        #expect(Self.size("<p>Box 1</p><p>Headboard</p><p>40\"W x 20\"D x 8\"H</p>") == [nil, nil, nil])
        #expect(Self.size("<p>Box 1</p><p>Dimensions</p><p>40\"W x 20\"D x 8\"H</p>") == [nil, nil, nil])
        #expect(Self.size("<li>Shipping</li><li>Returns</li><p>84\"W x 36\"D x 30\"H</p>") == [84, 36, 30])
        #expect(Self.size("<p>Shipping</p><p>$49</p><p>84\"W x 36\"D x 30\"H</p>") == [84, 36, 30])
        #expect(
            Self.size("<h2>Details</h2><p>You'll also love the wipe-clean fabric.</p><p>84\"W x 36\"D x 30\"H</p>")
                == [84, 36, 30])
        #expect(
            Self.size(
                "<h2>Size</h2><div><span>Size (<!-- -->in.<!-- -->): </span><span>11.8 (width) x 23.6 (Height) x"
                    + " 25.2 (Length)</span></div>") == [12, 25, 24])
        #expect(Self.size("<p>Shipping carton dimensions</p><p>40\"W x 20\"D x 8\"H</p>") == [nil, nil, nil])
        #expect(
            Self.size("<h2>Dimensions</h2><div>You'll also love</div><div>Other 72\"W x 30\"D x 33\"H</div>")
                == [nil, nil, nil])
    }

    @Test(
        arguments: [
            ("?ref=feed&utm_source=a", "/p/1", PageMove.same), ("?variant=2", "/p/1", .lostQuery),
            ("?variant=2", "/p/1/?variant=2&x=1", .same), ("?variant=2", "/sofas/1", .elsewhere(losesQuery: true)),
            ("?ref=feed", "/sofas/1", .elsewhere(losesQuery: false)),
        ])
    func aMoveIsToldFromWhatTheAddressLost(query: String, target: String, move: PageMove) throws {
        let from = try #require(URL(string: "https://shop.example.com/p/1" + query))
        #expect(PageMove(from: from, to: URL(string: "https://www.example.com" + target)) == move)
    }

    @Test func aButtonsBlocksAreOneLineAndNameTheSection() {
        let lines = Self.page(
            "<button><div>Dimensions</div><div>+</div></button><p>30\"W x 20\"D</p>"
                + "<h3><button><span>Care</span></button></h3><p>Wipe.</p>")
        #expect(lines.visibleText == "Dimensions +\n30\"W x 20\"D\nCare\nWipe.")
        #expect(lines.detailsText == "30\"W x 20\"D")
        let unclosed = Self.page("<button>Open" + String(repeating: "<p>Made-up words.</p>", count: 40))
        #expect(unclosed.visibleText.split(separator: "\n").count > 15)
    }

    @Test func attributesAreReadInOnePass() {
        let attribute = { ProductPageHTML.Reader.attribute($0, in: $1) }
        #expect(attribute("rel", #" data-rel="no" REL = 'canonical' href=/p/1"#) == "canonical")
        #expect(attribute("href", #" rel="canonical" href=/p/1"#) == "/p/1")
        #expect(attribute("role", " disabled role") == nil && attribute("id", #" id="open"#) == "open")
        // Quadratic before: a run this long took hours.
        #expect(attribute("role", " " + String(repeating: "a", count: 2_000_000) + " role=menu") == "menu")
        let hostile = "<div role " + String(repeating: "a", count: 1_000_000) + "><p>Made-up words.</p>"
        #expect(Self.page(hostile).visibleText == "Made-up words.")
    }

    @Test(
        arguments: [
            (nil, 60), ("5", 60), ("90", 90), ("Thu, 31 Dec 2026 12:05:00 GMT", 300), ("soon", .infinity),
            ("1e999", .infinity),
        ] as [(String?, Double)])
    func aRetryAfterIsSecondsOrADate(asked: String?, wait: Double) throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-31T12:00:00Z"))
        #expect(SuggestionPageSizePass.wait(asked: asked, now: now) == wait)
    }
}
