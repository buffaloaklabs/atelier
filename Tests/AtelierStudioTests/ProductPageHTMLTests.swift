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
}
