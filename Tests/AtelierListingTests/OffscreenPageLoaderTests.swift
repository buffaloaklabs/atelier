import AtelierStudio
import Foundation
import Synchronization
import Testing

@testable import AtelierListing

/// The offscreen WebKit loader, reading the made-up pages from disk under `.offline`, every request blocked
/// (decision 433).
@Suite(.serialized)
struct OffscreenPageLoaderTests {
    private func load(_ name: String, loader: OffscreenPageLoader = OffscreenPageLoader(policy: .offline))
        async throws -> ProductPage
    {
        try await loader.load(listingsFolder.appending(path: "\(name).html")) { _ in }
    }

    private func expected(_ name: String) throws -> ProductPage {
        let url = listingsFolder.appending(path: "pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    @Test func readsJSONLDAndModels() async throws {
        for name in ["jsonld-product-3dmodel", "ar-links", "several-products", "malformed-jsonld", "visible-text-only"]
        {
            let page = try await load(name)
            let hand = try expected(name)
            #expect(page.title == hand.title, "\(name)")
            #expect(page.canonicalURL == hand.canonicalURL, "\(name)")
            #expect(page.jsonLD.map(Self.squeezed) == hand.jsonLD.map(Self.squeezed), "\(name)")
            #expect(page.arLinks == hand.arLinks, "\(name)")
            #expect(page.modelViewers == hand.modelViewers, "\(name)")
            #expect(page.openGraphImages == hand.openGraphImages, "\(name)")
            #expect(page.images.map(\.url) == hand.images.map(\.url), "\(name)")
            for line in hand.visibleText.split(separator: "\n") {
                #expect(Self.squeezed(page.visibleText).contains(Self.squeezed(String(line))), "\(name): \(line)")
            }
            #expect(page.finalURL.hasPrefix("file://"))
        }
    }

    @Test func readsMicrodata() async throws {
        let page = try await load("microdata-gtin")
        let item = try #require(page.microdata.first)
        #expect(item.type == "https://schema.org/Product")
        #expect(item.properties["gtin13"] == ["2001234567893"])
        #expect(item.properties["brand"] == ["Larkspur Supply"])
        #expect(item.properties["price"] == ["149.00"])
        #expect(item.properties["priceCurrency"] == ["USD"])
        let listing = ListingParser.parse(page)
        #expect(listing.identifiers.first?.key == "gtin:02001234567893")
    }

    /// A collapsed dimensions panel and a closed `details` are read into `detailsText`; `innerText` leaves them out
    /// (decision 450).
    @Test func readsCollapsedDimensionSections() async throws {
        let page = try await load("product-group")
        let details = try #require(page.detailsText)
        #expect(details.contains("Overall: 90\" w x 38\" d x 34\" h"))
        #expect(details.contains("Frame Made-up kiln-dried wood"))
        #expect(!page.visibleText.contains("Overall: 90"))
        #expect(page.visibleText.contains("Shop the Collection"))
        #expect(!details.contains("60\"W"))
    }

    /// A blank page in place of the product is a refusal, not a page without a product (decision 450).
    @Test func aBlankPageIsARefusal() async throws {
        await #expect(throws: PageLoadError.blocked(site: "The site", status: nil)) {
            _ = try await load("refusal-page")
        }
        await #expect(throws: PageLoadError.blocked(site: "The site", status: nil)) {
            _ = try await load("blocked")
        }
    }

    @Test func runsPageScripts() async throws {
        let page = try await load("script-rendered")
        #expect(page.jsonLD.contains { $0.contains("Made-Up Floor Lamp") })
        #expect(page.visibleText.contains("64\" H"))
    }

    @Test func offlinePolicyBlocksEveryRequest() async throws {
        let beacon = Mutex<String?>(nil)
        let loader = OffscreenPageLoader(policy: .offline, onDebugBeacon: { value in beacon.withLock { $0 = value } })
        _ = try await load("script-rendered", loader: loader)
        // The page inserts its record only once its HTTP and WebSocket requests have answered, so the read that
        // finds the record sees their outcome: both blocked (decision 456).
        #expect(beacon.withLock { $0 } == "blocked")
    }

    @Test func offlineRefusesAWebAddress() async {
        await #expect(throws: PageLoadError.notAWebAddress) {
            _ = try await OffscreenPageLoader(policy: .offline).load(URL(string: "https://shop.example.com/p/a")!) {
                _ in
            }
        }
    }

    @Test func aPageThatNeverSettlesStopsAtTheCap() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appending(path: "restless.html")
        try Data(
            """
            <!DOCTYPE html><!-- Made up: its text changes every 200 ms and never settles. -->
            <html><head><title>Restless</title></head><body><p id="t">0</p>
            <script>var n = 0; setInterval(function () { document.getElementById("t").textContent = String(++n); }, 200);</script>
            </body></html>
            """.utf8
        ).write(to: page)
        let loader = OffscreenPageLoader(
            policy: .offline,
            timing: .init(
                navigation: .seconds(3), settle: .seconds(2), total: .seconds(3), interval: .milliseconds(300)))
        let start = ContinuousClock.now
        let result = try await loader.load(page) { _ in }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(result.title == "Restless")
    }

    /// A page whose script never yields after the load: the reads never answer, and the total limit still ends the
    /// load on time and drops the view (decision 456).
    @Test func aPageThatNeverYieldsStopsAtTheTotalLimit() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appending(path: "busy.html")
        try Data(
            """
            <!DOCTYPE html><!-- Made up: once loaded, its script loops for good. -->
            <html><head><title>Busy</title></head><body><p>Made-up busy page</p>
            <script>window.addEventListener("load", function () { setTimeout(function () { for (;;) {} }, 0); });</script>
            </body></html>
            """.utf8
        ).write(to: page)
        let loader = OffscreenPageLoader(
            policy: .offline,
            timing: .init(
                navigation: .seconds(10), settle: .seconds(30), total: .seconds(3), interval: .milliseconds(300)))
        let start = ContinuousClock.now
        await #expect(throws: PageLoadError.timedOut) { _ = try await loader.load(page) { _ in } }
        #expect(ContinuousClock.now - start < .seconds(6))
        #expect(await MainActor.run { PageSession.liveViews } == 0)
    }

    @Test func cancelStopsTheLoad() async throws {
        let loader = OffscreenPageLoader(
            policy: .offline, timing: .init(navigation: .seconds(10), settle: .seconds(10), total: .seconds(20)))
        let url = listingsFolder.appending(path: "visible-text-only.html")
        let task = Task { try await loader.load(url) { _ in } }
        task.cancel()
        let start = ContinuousClock.now
        await #expect(throws: PageLoadError.canceled) { _ = try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    static func squeezed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
