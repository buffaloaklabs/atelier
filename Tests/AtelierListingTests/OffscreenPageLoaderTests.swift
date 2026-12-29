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

    /// One file is the reader for the hidden view and the Safari extension (decision 500): a single expression whose
    /// value is the page's JSON, with no top-level `return`, which a script injected by `scripting.executeScript` cannot
    /// have.
    @Test @MainActor func theReadingScriptIsOneExpression() throws {
        let script = try #require(OffscreenRules.extractionScript)
        let body = script.components(separatedBy: "\n").filter { !$0.hasPrefix("//") }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(body.hasPrefix("(() => {"))
        #expect(body.hasSuffix("})();"))
    }

    @Test func readsJSONLDAndModels() async throws {
        for name in [
            "jsonld-product-3dmodel", "ar-links", "several-products", "malformed-jsonld", "visible-text-only",
            "sectional-variants", "selection-controls-only", "selection-noise", "paint-labeled", "paint-generic",
            "paint-related-first", "paint-lab-only", "cylindo-viewer",
        ] {
            let page = try await load(name)
            let hand = try expected(name)
            #expect(page.title == hand.title, "\(name)")
            #expect(page.canonicalURL == hand.canonicalURL, "\(name)")
            #expect(page.jsonLD.map(Self.squeezed) == hand.jsonLD.map(Self.squeezed), "\(name)")
            #expect(page.arLinks == hand.arLinks, "\(name)")
            #expect(page.modelViewers == hand.modelViewers, "\(name)")
            #expect(page.cylindoViewers == hand.cylindoViewers, "\(name)")
            #expect(page.openGraphImages == hand.openGraphImages, "\(name)")
            #expect(page.images == hand.images, "\(name)")
            #expect((page.selectedControls ?? []) == (hand.selectedControls ?? []), "\(name)")
            #expect(page.metaDescription == hand.metaDescription, "\(name)")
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

    /// Details panels, a toggle sharing its panel's ID, and the sections' order (decision 1090): a collapsed Details
    /// accordion is read, a cookie banner's Details tab is not, and a toggle whose `aria-controls` names its own ID
    /// reads the panel that shares it.
    @Test func readsDetailsPanelsAndPanelsSharingTheirTogglesID() async throws {
        let accordion = try #require(try await load("details-accordion").detailsText)
        #expect(accordion.contains("Size:\nW: 19.69 x H: 21.65 x D: 15.75\nin"))
        #expect(!accordion.contains("Cookie"))
        #expect(!accordion.contains("made-up side table"))
        let tabs = try #require(try await load("shared-id-tabs").detailsText)
        #expect(tabs.hasPrefix("Made-Up Corner Sectional\nHeight (in): 28½\nWidth (in): 110¼"))
        #expect(tabs.contains("made-up outdoor sectional"))
        #expect(!tabs.contains("Overview"))
        let list = try #require(try await load("size-list").detailsText)
        #expect(list.hasPrefix("MADE-UP BRAIDED DOOR MAT (900002)\n24\" x 36\", 1\"D, 6 lbs.\n30\" x 48\""))
        for name in ["details-accordion", "shared-id-tabs", "size-list"] {
            let page = try await load(name)
            #expect(page.detailsText == (try expected(name)).detailsText, "\(name)")
        }
    }

    /// The evidence of the choice a person made on the page: checked controls with their groups, the lines around the
    /// title, lazy photos' declared widths, captions and swatches inside controls (decision 542).
    @Test func readsTheSelectionsEvidence() async throws {
        let page = try await load("sectional-variants")
        #expect(
            page.selectedControls?.contains(ProductPage.SelectedControl(group: "Pick your legs", value: "Walnut"))
                == true)
        #expect(page.titleBlockText?.contains("Made-Up Snow\n·\nRight Hand Facing Chaise") == true)
        #expect(page.images.contains { $0.declaredWidth == 1920 && $0.width == 0 })
        #expect(page.images.contains { $0.caption == "Shown in Made-Up Slate with oak legs" })
        #expect(page.images.contains { $0.alt == "Made-Up Snow" && $0.inControl == true })
        let controls = try await load("selection-controls-only")
        #expect(
            controls.selectedControls == [
                ProductPage.SelectedControl(group: "Fabric", value: "Made-Up Moss"),
                ProductPage.SelectedControl(group: "Leg finish", value: "Matte Black"),
            ])
    }

    /// Only the product's own controls are its choice: not a related product's checked swatch, a fabric protection
    /// checkbox, a quantity or a select on its placeholder (decision 554).
    @Test func readsOnlyTheProductsOwnControls() async throws {
        let page = try await load("selection-noise")
        #expect(
            page.selectedControls == [
                ProductPage.SelectedControl(group: "Fabric", value: "Made-Up Fern"),
                ProductPage.SelectedControl(group: "Leg finish", value: "Walnut"),
            ])
        let selection = try #require(ListingParser.parse(page).selection)
        #expect(!selection.options.contains { ["Oak", "1"].contains($0.value) || $0.value.contains("protection") })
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

    /// A page that shows no model until its 3D button is clicked: the hidden view clicks it once, not the AR button or
    /// the link to another page, holds the page when the button navigates, and reads the model file the viewer
    /// downloaded and the `blob:` address it gave `<model-viewer>` (decision 800). The site's name is read for the
    /// maker (decision 801). WebKit lists no `file` download among a page's resources, so the model's host is a
    /// listener on this Mac, the one address the offline rules let through.
    @Test func clicksTheViewerButtonForAModelLoadedLater() async throws {
        let listener = try LocalListener()
        defer { listener.stop() }
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try String(contentsOf: listingsFolder.appending(path: "viewer-button.html"), encoding: .utf8)
            .replacingOccurrences(of: "https://models.example.com", with: "http://127.0.0.1:\(listener.port)")
        try html.write(to: folder.appending(path: "viewer-button.html"), atomically: true, encoding: .utf8)
        let beacon = Mutex<String?>(nil)
        let loader = OffscreenPageLoader(
            policy: .offline, onDebugBeacon: { value in beacon.withLock { $0 = value } }, localPort: listener.port)
        let page = try await loader.load(folder.appending(path: "viewer-button.html")) { _ in }
        #expect(beacon.withLock { $0 } == "viewer")
        #expect(page.viewerControl == "See in 3D")
        #expect(page.finalURL.hasSuffix("viewer-button.html"))
        let loaded = try #require(page.loadedModels)
        #expect(loaded.count == 1)
        #expect(
            loaded == ["http://127.0.0.1:\(listener.port)/jobs/made-up-stool/packaging/mesh.glb?version=1"])
        #expect(listener.connections == 1)
        #expect(page.modelViewers.first?.src?.hasPrefix("blob:") == true)
        #expect(page.siteName == "Larkspur Supply")
        #expect(page.title == "Made-Up Stool | Larkspur Supply")
    }

    /// The made-up display's page in a folder of its own, with a viewer's page for each of `codes`.
    private func displayPage(viewersFor codes: [String], in folder: URL) throws -> URL {
        let html = try String(contentsOf: listingsFolder.appending(path: "viewer-page.html"), encoding: .utf8)
            .replacingOccurrences(
                of: "VIEWERS",
                with: String(folder.absoluteString.dropLast(folder.absoluteString.hasSuffix("/") ? 1 : 0)))
        let page = folder.appending(path: "made-up-display-mk65x1.html")
        try html.write(to: page, atomically: true, encoding: .utf8)
        let viewers = folder.appending(path: "3d")
        try FileManager.default.createDirectory(at: viewers, withIntermediateDirectories: true)
        for code in codes {
            let viewer = "<model-viewer src=\"https://media.example.com/\(code).glb\" ar></model-viewer>"
            try viewer.write(
                to: viewers.appending(path: "DISPLAY_\(code)_360.html"), atomically: true, encoding: .utf8)
        }
        return page
    }

    /// The viewer a site keeps on a page of its own is followed, and of one for each size, this product's (decision
    /// 1858); everything else stays the product's page.
    @Test func followsTheProductsOwnViewerPage() async throws {
        let folder = try temporaryDirectory().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try displayPage(viewersFor: ["MK55X1", "MK65X1"], in: folder)
        let page = try await OffscreenPageLoader(policy: .offline).load(url) { _ in }
        #expect(page.viewerPage?.hasSuffix("/3d/DISPLAY_MK65X1_360.html") == true)
        let listing = ListingParser.parse(page)
        #expect(listing.pageModels.map(\.url) == ["https://media.example.com/MK65X1.glb"])
        #expect(page.finalURL.hasSuffix("made-up-display-mk65x1.html"))
        #expect(listing.name == "Made-Up Display 65")
        // An address with commas is one address (decision 1857).
        #expect(page.images.map(\.url) == ["https://media.example.com/display-front?io=transform:fill,width:1536"])
        // The product's size, not the package's nor another product's (decision 1859).
        #expect(page.detailsText?.contains("Speaker") == false)
        #expect(listing.dimensions.width.map { ($0.value * 1000).rounded() } == 1440)
        #expect(listing.dimensions.height.map { ($0.value * 1000).rounded() } == 826)
        #expect(listing.dimensions.depth.map { ($0.value * 1000).rounded() } == 25)
    }

    /// A viewer's page that is missing leaves the product's page as it was read.
    @Test func aMissingViewerPageLeavesThePage() async throws {
        let folder = try temporaryDirectory().resolvingSymlinksInPath()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try displayPage(viewersFor: ["MK55X1"], in: folder)
        let page = try await OffscreenPageLoader(policy: .offline).load(url) { _ in }
        #expect(ListingParser.parse(page).pageModels.isEmpty)
        #expect(page.title == "Made-Up Display 65 | Larkspur Supply")
    }

    private func load(html: String, in folder: URL, named name: String = "page.html") async throws -> ProductPage {
        let file = folder.appending(path: name)
        try Data(html.utf8).write(to: file)
        return try await OffscreenPageLoader(policy: .offline).load(file) { _ in }
    }

    /// The cart drawer's form, written before the product's, is not the product's (decision 2027).
    @Test(arguments: [
        #"<div class="drawer"><h2>You may also like</h2>FORM</div>"#, "<aside>FORM</aside>",
        #"<div role="dialog">FORM</div>"#, #"<div class="drawer">FORM</div>"#,
    ])
    func aCartDrawersFormIsNotTheProducts(_ drawer: String) async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let form = """
            <form><fieldset><legend>Color</legend><label><input type="radio" name="c" value="Oak" checked>Oak</label>
            </fieldset><button>Add to cart</button></form>
            """
        let page = try await load(
            html: """
                <!DOCTYPE html><!-- Made up: a store that writes its cart drawer first. --><title>Made-Up Sectional</title>
                <body>\(drawer.replacingOccurrences(of: "FORM", with: form))
                <main><h1>Made-Up Sectional</h1><form><fieldset><legend>Configuration</legend>
                <label><input type="radio" name="k" value="Right-arm chaise" checked>Right-arm chaise</label></fieldset>
                <button>Add to cart</button></form></main></body>
                """, in: folder)
        #expect(
            page.selectedControls == [ProductPage.SelectedControl(group: "Configuration", value: "Right-arm chaise")])
    }

    /// A page that sends the browser on while it loads is read where it leads (decision 2026).
    @Test func aPageThatMovesOnWhileLoadingIsFollowed() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("<!DOCTYPE html><title>Made-Up Stool</title><h1>Made-Up Stool</h1>".utf8)
            .write(to: folder.appending(path: "second.html"))
        let page = try await load(
            html: """
                <!DOCTYPE html><head><title>Moving</title><script>location.replace("second.html");</script></head>
                <body><h1>Moving</h1></body>
                """, in: folder)
        #expect(page.title == "Made-Up Stool")
    }

    /// A page with a model of its own is never clicked (decision 800).
    @Test func aPageWithAModelIsNotClicked() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "linked.html")
        try Data(
            """
            <!DOCTYPE html><!-- Made up: a page that links its model and has a 3D button too. -->
            <html><head><title>Made-Up Bench</title></head><body><h1>Made-Up Bench</h1>
            <a rel="ar" href="https://models.example.com/made-up-bench/bench.usdz">AR</a>
            <button type="button" onclick="window.__madeUpBeacon = 'clicked'">See in 3D</button>
            </body></html>
            """.utf8
        ).write(to: file)
        let beacon = Mutex<String?>(nil)
        let loader = OffscreenPageLoader(policy: .offline, onDebugBeacon: { value in beacon.withLock { $0 = value } })
        let page = try await loader.load(file) { _ in }
        #expect(page.arLinks == ["https://models.example.com/made-up-bench/bench.usdz"])
        #expect(page.viewerControl == nil)
        #expect(beacon.withLock { $0 } == "")
    }

    /// An emoji across the 100,000-character cut of the visible text is not split, and a lone surrogate in the title is
    /// written as U+FFFD, so the reading decodes (decision 803).
    @Test func aCutNeverSplitsASurrogatePair() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "emoji.html")
        try Data(
            """
            <!DOCTYPE html><!-- Made up: an emoji across the cut, and a title with a lone surrogate. -->
            <html><head><title>Made-Up Lamp</title></head><body><p id="t"></p>
            <script>
              document.getElementById("t").textContent = "a".repeat(99999) + "\\uD83D\\uDE00 made-up tail";
              document.title = "Made-Up Lamp \\uD83D";
            </script>
            </body></html>
            """.utf8
        ).write(to: file)
        let page = try await OffscreenPageLoader(policy: .offline).load(file) { _ in }
        #expect(page.title == "Made-Up Lamp \u{FFFD}")
        #expect(page.visibleText.hasPrefix("aaaa"))
        #expect(!page.visibleText.contains("\u{FFFD}"))
        #expect(page.visibleText.utf16.count <= ProductPage.maximumVisibleText)
        #expect(page.visibleText.utf16.count >= 99_999)
    }

    /// A Cylindo viewer's live `features`, which the page's script sets and only the page's world sees, win over its
    /// `configuration` attribute, and the viewer laid out comes before the hidden thumbnails (decision 858).
    @Test func aCylindoViewersLiveFeaturesWinAndTheVisibleViewerComesFirst() async throws {
        let viewers = try #require(try await load("cylindo-viewer").cylindoViewers)
        #expect(
            viewers.map(\.configuration) == [
                "UPHOLSTERY:FAB07,LEG%20FINISH:WAL,WIDTH%201:72,OPTION1%20VALUE:FULL%2C%20QUEEN%3A%202",
                "UPHOLSTERY:FAB01,LEG%20FINISH:WAL,WIDTH%201:72",
            ])
    }

    @Test func runsPageScripts() async throws {
        let page = try await load("script-rendered")
        #expect(page.jsonLD.contains { $0.contains("Made-Up Floor Lamp") })
        #expect(page.visibleText.contains("64\" H"))
    }

    @Test func offlinePolicyBlocksEveryRequest() async throws {
        let beacon = Mutex<String?>(nil)
        let loader = OffscreenPageLoader(policy: .offline, onDebugBeacon: { value in beacon.withLock { $0 = value } })
        // The made-up page, its tracker pointed at a listener on this Mac that answers every request, so a request
        // that was not blocked would arrive and mark the page "sent" (the re-review's R3).
        let listener = try LocalListener()
        defer { listener.stop() }
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let html = try String(contentsOf: listingsFolder.appending(path: "script-rendered.html"), encoding: .utf8)
            .replacingOccurrences(of: "https://tracker.example.com", with: "http://127.0.0.1:\(listener.port)")
            .replacingOccurrences(of: "wss://tracker.example.com", with: "ws://127.0.0.1:\(listener.port)")
        #expect(html.contains("127.0.0.1"))
        let page = folder.appending(path: "script-rendered.html")
        try html.write(to: page, atomically: true, encoding: .utf8)
        _ = try await loader.load(page) { _ in }
        // The page inserts its record only once its HTTP and WebSocket requests have answered, so the read that
        // finds the record sees their outcome: both blocked, and nothing reached the listener (decision 456).
        #expect(beacon.withLock { $0 } == "blocked")
        #expect(listener.connections == 0)
    }

    @Test func offlineRefusesAWebAddress() async {
        await #expect(throws: PageLoadError.notAWebAddress) {
            _ = try await OffscreenPageLoader(policy: .offline).load(URL(string: "https://shop.example.com/p/a")!) {
                _ in
            }
        }
    }

    /// A page whose text never stops changing is read until the settle limit and returned, not timed out (decision 650).
    /// The total limit is far past the settle limit, so only the settle limit can end the load, however long a busy
    /// runner takes to start the page; and the reads are far apart, so however WebKit throttles a windowless page's
    /// timers, each read sees new text and the page cannot settle early.
    @Test func aPageThatNeverSettlesStopsAtTheCap() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appending(path: "restless.html")
        try Data(
            """
            <!DOCTYPE html><!-- Made up: its text changes every 100 ms and never settles. -->
            <html><head><title>Restless</title></head><body><p id="t">0</p>
            <script>var n = 0; setInterval(function () { document.getElementById("t").textContent = String(++n); }, 100);</script>
            </body></html>
            """.utf8
        ).write(to: page)
        let settle = Duration.seconds(3)
        let interval = Duration.milliseconds(1500)
        let loader = OffscreenPageLoader(
            policy: .offline,
            timing: .init(navigation: .seconds(30), settle: settle, total: .seconds(60), interval: interval))
        let settling = Mutex<ContinuousClock.Instant?>(nil)
        let result = try await loader.load(page) { progress in
            if progress == .settling { settling.withLock { $0 = .now } }
        }
        let elapsed = ContinuousClock.now - (try #require(settling.withLock { $0 }))
        #expect(result.title == "Restless")
        // A page that settled would end after its second read, one interval in; the limit ends the load at the first
        // read past it.
        #expect(elapsed >= settle, "settling ended after \(elapsed)")
        #expect(elapsed < settle + interval + .seconds(10), "settling ended after \(elapsed)")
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

/// A listener on 127.0.0.1 at a port the system picks, answering every connection with a 200 that any origin may read,
/// and counting the connections: what an unblocked request would reach.
final class LocalListener: Sendable {
    let port: UInt16
    private let socket: Int32
    private let count = Mutex(0)
    private let running = Mutex(true)

    var connections: Int { count.withLock { $0 } }

    init() throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) }
        }
        guard bound == 0, Darwin.listen(fd, 8) == 0 else {
            close(fd)
            throw POSIXError(.EADDRINUSE)
        }
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        port = UInt16(bigEndian: address.sin_port)
        socket = fd
        let thread = Thread { [self] in serve() }
        thread.start()
    }

    private func serve() {
        while running.withLock({ $0 }) {
            var poller = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, 100) > 0 else { continue }
            let client = accept(socket, nil, nil)
            guard client >= 0 else { continue }
            count.withLock { $0 += 1 }
            var buffer = [UInt8](repeating: 0, count: 4096)
            _ = read(client, &buffer, buffer.count)
            let answer =
                "HTTP/1.1 200 OK\r\nAccess-Control-Allow-Origin: *\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok"
            _ = answer.withCString { write(client, $0, strlen($0)) }
            close(client)
        }
    }

    func stop() {
        running.withLock { $0 = false }
        close(socket)
    }
}
