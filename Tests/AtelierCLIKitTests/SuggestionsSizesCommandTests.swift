#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierCLIKit

    /// A made-up network that does something as each request comes, before `base` answers.
    private struct HookedTransport: HTTPTransport {
        let base: StandInTransport
        let hook: @Sendable (URL) -> Void

        func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
            hook(request.url)
            return try await base.data(for: request)
        }

        func download(
            _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
        ) async throws(TransportError) {
            throw .unreachable("no download is made here")
        }
    }

    /// `atelier suggestions sizes` (decisions 2139 to 2142) over the made-up plugin `example-pages`, made-up pages on
    /// `example.com` and a stand-in transport: no network, no model, a temporary data directory, no real wait.
    struct SuggestionsSizesCommandTests {
        static let source = "example-pages"
        static let now = Date(timeIntervalSince1970: 1_798_700_000)
        static let robots = "https://shop.example.com/robots.txt"

        static func address(_ id: String) -> String { "https://shop.example.com/p/\(id)" }

        static func product(
            _ id: String, page: String? = nil, source: String = source, kind: SuggestionKindReading = .kind(.sofa),
            size: ProductSize? = nil
        ) -> SuggestionProduct {
            SuggestionProduct(
                id: id, sources: [ProductSourceRef(source: source, itemID: id)], identifiers: [],
                name: "Made-Up \(id)", maker: nil, category: nil, kindReading: kind, size: size, prices: [],
                pageURL: page ?? address(id), photoURL: nil)
        }

        static func html(_ dimensions: String?) -> StandInTransport.Stub {
            let size = dimensions.map { "<h2>Dimensions</h2><p>\($0)</p>" } ?? ""
            return .body(Data("<title>Made-Up Sofa</title><h1>Made-Up Sofa</h1>\(size)".utf8))
        }

        static let sized = html("84\"W x 36\"D x 30\"H")
        static let allowsAll = StandInTransport.Stub.body(Data("User-agent: *\nDisallow:\n".utf8))

        /// A data directory with the plugin installed, a catalog file with its terms, and `products` indexed.
        static func dataDirectory(
            _ products: [SuggestionProduct], access: String = "allowed", store: Bool = true
        ) async throws -> URL {
            let data = try temporaryDirectory()
            let fixture = BakeoffCommandSupport.playbookRoot.deletingLastPathComponent()
                .appending(path: "Fixtures/plugins/example-pages")
            let installer = PluginInstaller(
                store: PluginStore(dataDirectory: data), fetcher: StandInSourceFetcher(), now: { now })
            _ = try installer.accept(try await installer.prepare(.folder(fixture)))
            let folder = data.appending(path: "suggestions/sources/\(source)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let header =
                #"{"type":"header","formatVersion":1,"source":"\#(source)","termsVersion":"2026-12-01","complete":true,"terms":{"mayStoreProducts":\#(store),"mayKeepPhotos":false,"mayKeepModels":false,"mayShowInApp":true,"refreshDays":14,"automatedAccess":"\#(access)"}}"#
            try Data((header + "\n").utf8).write(to: folder.appending(path: "2026-12-30.catalog.jsonl"))
            try SuggestionStore(dataDirectory: data).write(products: products)
            return data
        }

        static func clean(_ data: URL) {
            try? PluginStore(dataDirectory: data).remove(source)
            try? FileManager.default.removeItem(at: data)
        }

        /// Runs the command and returns its exit code, what it printed and the waits it asked for.
        static func run(
            _ arguments: [String] = [], source: String = source, data: URL, transport: (any HTTPTransport)?,
            now: Date = now
        ) async throws -> (code: Int32, console: CapturedConsole, waits: [Duration]) {
            let environment = BakeoffCommandSupport.environment(
                data: data,  // `ATELIER_DATA_DIR`, a temporary folder.
                resolveModel: { name in throw ArgumentParser.ValidationError("No model may be made here: \(name)") })
            let captured = CapturedConsole()
            let waits = Mutex<[Duration]>([])
            var code: Int32 = 0
            do {
                try await SuggestionsCommand.$now.withValue(now) {
                    try await SuggestionsCommand.$pageSleep.withValue({ wait in waits.withLock { $0.append(wait) } }) {
                        try await SuggestionsCommand.$transport.withValue(transport) {
                            try await CommandEnvironment.$current.withValue(environment) {
                                try await SuggestionsCommand.execute(
                                    ["sizes", source] + arguments, console: captured.console)
                            }
                        }
                    }
                }
            } catch let exit as ExitCode {
                code = exit.rawValue
            }
            return (code, captured, waits.withLock { $0 })
        }

        static func pages(_ transport: StandInTransport) -> [String] {
            transport.requests.map(\.url.absoluteString).filter { $0 != robots }
        }

        // MARK: What is read

        /// Furniture with no size, each address once: a sized product, one that is not furniture, one already read and
        /// one of another source are left alone; products that share a page all get its size.
        @Test func readsEachPageOnceAndKeepsTheAppsRecords() async throws {
            let size = ProductSize(width: 2, depth: 1, height: 1, readFrom: .fields)
            let data = try await Self.dataDirectory([
                Self.product("a"), Self.product("b", page: Self.address("a") + "#blue"), Self.product("c"),
                Self.product("sized", size: size), Self.product("lampshade", kind: .notFurniture),
                Self.product("read"), Self.product("other", source: "made-up"),
                Self.product("elsewhere", page: "https://other.example.com/p/1"),
            ])
            defer { Self.clean(data) }
            let store = SuggestionStore(dataDirectory: data)
            let earlier = PageSizeRecord(
                source: Self.source, itemID: "read", productID: "read", width: 1, depth: 1, height: nil,
                pageURL: Self.address("read"), readAt: Self.now)
            try store.recordPageSize(earlier)
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): Self.sized, Self.address("c"): Self.html(nil),
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 0, "\(run.console.errorText)")
            #expect(
                transport.requests.map(\.url.absoluteString) == [Self.robots, Self.address("a"), Self.address("c")])
            let records = try store.pageSizes()
            #expect(records.map(\.itemID) == ["a", "b", "read"])
            #expect(records[2] == earlier)
            #expect(records[1].pageURL == Self.address("a") + "#blue")
            #expect(abs(records[0].width - 84 * 0.0254) < 0.001 && abs(records[0].depth - 36 * 0.0254) < 0.001)
            #expect(try store.pageSizesForMatching().sizes.applied(to: store.products()[0]).record != nil)
            #expect(try store.pageAttempts().map(\.itemID) == ["c"])
            let text = run.console.outputText
            #expect(text.contains("3 products of example-pages have no size, on 2 pages to read."), "\(text)")
            #expect(text.contains("1 more have no https page on the hosts"), "\(text)")
            #expect(text.contains("2 pages read: 1 with a size, for 2 products, and 1 without one."), "\(text)")
            #expect(text.contains("Status: finished."), "\(text)")
        }

        /// Every size a page offers is kept, as the app keeps them.
        @Test func keepsEverySizeAPageOffers() async throws {
            let page = """
                <title>Made-Up Sofa</title><script type="application/ld+json">{"@type":"ProductGroup","name":"Made-Up Sofa",
                "hasVariant":[{"@type":"Product","name":"Made-Up Sofa, 72 in","width":"72 in","depth":"36 in","height":"30 in"},
                {"@type":"Product","name":"Made-Up Sofa, 84 in","width":"84 in","depth":"36 in","height":"30 in"}]}</script><h1>Made-Up Sofa</h1>
                """
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            let transport = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): .body(Data(page.utf8))])
            _ = try await Self.run(data: data, transport: transport)
            let record = try #require(try SuggestionStore(dataDirectory: data).pageSizes().first)
            #expect(record.options?.count == 2, "\(record)")
        }

        /// A page with no size, and one that is gone, are not asked for again within the terms' 14 days.
        @Test func aPageWithNoSizeIsLeftUntilTheRefreshDays() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("b")])
            defer { Self.clean(data) }
            func transport() -> StandInTransport {
                StandInTransport([
                    Self.robots: Self.allowsAll, Self.address("a"): Self.html(nil),
                    Self.address("b"): .body(Data(), status: 404),
                ])
            }
            let first = try await Self.run(data: data, transport: transport())
            #expect(first.console.outputText.contains("1 gone"), "\(first.console.outputText)")
            let second = transport()
            _ = try await Self.run(data: data, transport: second, now: Self.now.addingTimeInterval(13 * 86_400))
            #expect(second.requests.isEmpty)
            let third = transport()
            _ = try await Self.run(data: data, transport: third, now: Self.now.addingTimeInterval(14 * 86_400))
            #expect(Self.pages(third).count == 2)
        }

        // MARK: Terms

        @Test(arguments: [("feed", true), ("none", true), ("allowed", false)])
        func aSourceWhoseTermsDoNotAllowItIsRefusedBeforeAnyRequest(access: String, store: Bool) async throws {
            let data = try await Self.dataDirectory([Self.product("a")], access: access, store: store)
            defer { Self.clean(data) }
            let transport = StandInTransport()
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 2)
            #expect(run.console.errorText.contains("The terms of example-pages"), "\(run.console.errorText)")
            #expect(transport.requests.isEmpty)
        }

        @Test func theOwnersTighteningIsFollowed() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            try PluginStore(dataDirectory: data).updateTrust {
                $0.plugins[Self.source]?.tightenings = TermsTightenings(automatedAccess: .feed)
            }
            let transport = StandInTransport()
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 2 && transport.requests.isEmpty)
            #expect(run.console.errorText.contains("its feed alone"), "\(run.console.errorText)")
        }

        @Test func anUnknownSourceABadLimitAndNoTransportAreRefused() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            #expect(try await Self.run(source: "nothing-here", data: data, transport: nil).code == 2)
            #expect(try await Self.run(source: "made-up", data: data, transport: nil).code != 0)
            #expect(try await Self.run(data: data, transport: nil).code == 1)
            await #expect(throws: (any Error).self) {
                _ = try await Self.run(["--limit", "0"], data: data, transport: nil)
            }
        }

        // MARK: Robots, pace and stops

        @Test func robotsIsFollowedThroughRedirects() async throws {
            let data = try await Self.dataDirectory(["a", "private/b", "c", "d"].map { Self.product($0) })
            defer { Self.clean(data) }
            func to(_ path: String) -> StandInTransport.Stub {
                .body(Data(), status: 302, headers: ["Location": "https://shop.example.com\(path)"])
            }
            let moved = StandInTransport.Stub.body(
                Data(
                    (#"<title>Made-Up C</title><script type="application/ld+json">{"@type":"Product","name":"Made-Up C"}</script>"#
                        + "<h2>Dimensions</h2><p>84\"W x 36\"D x 30\"H</p>").utf8))
            let transport = StandInTransport([
                Self.robots: .body(Data("User-agent: *\nDisallow: /p/private/\n".utf8)),
                Self.address("a"): to("/p/private/a"), Self.address("c"): to("/p/new-c"),
                Self.address("new-c"): moved, Self.address("d"): to("/"), "https://shop.example.com/": Self.sized,
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(!Self.pages(transport).contains { $0.contains("private") })
            let store = SuggestionStore(dataDirectory: data)
            // A product page that now leads to the home page takes none of its sizes.
            #expect(try store.pageSizes().map(\.itemID) == ["c"])
            #expect(try store.pageAttempts().map(\.itemID) == ["a", "d"])
            #expect(try store.pageAttempts().first?.outcome == .disallowed)
            #expect(run.console.outputText.contains("2 kept out by robots.txt"), "\(run.console.outputText)")
        }

        @Test func anUnreadableRobotsReadsNoPage() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            let transport = StandInTransport([
                Self.robots: .body(Data(), status: 500), Self.address("a"): Self.sized,
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3)
            #expect(Self.pages(transport).isEmpty)
            #expect(run.console.outputText.contains("robots.txt answered with status 500"), "\(run.console.outputText)")
        }

        /// A redirect to a host whose `robots.txt` cannot be read says nothing of the page: the others are read, and
        /// the page is asked for again rather than left for the refresh days.
        @Test func aPageBehindAnUnreadableRobotsIsAskedForAgain() async throws {
            let data = try await Self.dataDirectory(["a", "b"].map { Self.product($0) })
            defer { Self.clean(data) }
            let other = "https://img.example.com"
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, other + "/robots.txt": .body(Data(), status: 500),
                Self.address("a"): .body(Data(), status: 302, headers: ["Location": other + "/p/a"]),
                Self.address("b"): Self.sized,
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3, "\(run.console.outputText)")
            let store = SuggestionStore(dataDirectory: data)
            #expect(try store.pageAttempts().map(\.outcome) == [.failed])
            #expect(try store.pageSizes().map(\.itemID) == ["b"])
            #expect(!Self.pages(transport).contains(other + "/p/a"))
        }

        /// One host's unreadable `robots.txt` leaves its pages, and the other host's are read.
        @Test func anUnreadableRobotsLeavesOnlyItsHost() async throws {
            let data = try await Self.dataDirectory([
                Self.product("a"), Self.product("b", page: "https://img.example.com/p/b"),
            ])
            defer { Self.clean(data) }
            let transport = StandInTransport([
                Self.robots: .body(Data(), status: 500), "https://img.example.com/robots.txt": Self.allowsAll,
                "https://img.example.com/p/b": Self.sized,
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3 && run.console.outputText.contains("1 pages were left"), "\(run.console.outputText)")
            #expect(try SuggestionStore(dataDirectory: data).pageSizes().map(\.itemID) == ["b"])
        }

        /// Variants whose addresses all lead to their product's, at its old path or a new one, are no wall.
        @Test(arguments: ["/p/v", "/products/v"])
        func variantsThatLeadToTheirProductDoNotStopTheReading(path: String) async throws {
            let products = (1...6).map { Self.product("v\($0)", page: Self.address("v") + "?variant=\($0)") }
            let data = try await Self.dataDirectory(products)
            defer { Self.clean(data) }
            let record = #"<script type="application/ld+json">{"@type":"Product","name":"Made-Up v"}</script>"#
            var stubs = [
                Self.robots: Self.allowsAll,
                "https://shop.example.com" + path: .body(Data("<title>Made-Up v</title>\(record)".utf8)),
            ]
            for product in products {
                stubs[product.pageURL] = .body(Data(), status: 302, headers: ["Location": path])
            }
            let run = try await Self.run(data: data, transport: StandInTransport(stubs))
            #expect(run.code == 0, "\(run.console.outputText)")
            #expect(try SuggestionStore(dataDirectory: data).pageSizes().isEmpty)
        }

        /// The plugin allows one a second: four requests take three waits, in all about three seconds.
        @Test func requestsAreASecondApart() async throws {
            let data = try await Self.dataDirectory(["a", "b", "c"].map { Self.product($0) })
            defer { Self.clean(data) }
            var stubs = [Self.robots: Self.allowsAll]
            for id in ["a", "b", "c"] { stubs[Self.address(id)] = Self.sized }
            let run = try await Self.run(data: data, transport: StandInTransport(stubs))
            // The stand-in sleep returns at once, so each wait reaches further ahead: up to 1, 2 and 3 seconds.
            #expect(run.waits.count == 3)
            #expect(run.waits.last.map { $0 > .seconds(2) && $0 <= .seconds(3) } == true, "\(run.waits)")
        }

        @Test(arguments: [401, 403])
        func aRefusalStopsTheSourceAndComesLastNextTime(status: Int) async throws {
            let data = try await Self.dataDirectory(["a", "b", "c"].map { Self.product($0) })
            defer { Self.clean(data) }
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): Self.sized,
                Self.address("b"): .body(Data(), status: status), Self.address("c"): Self.sized,
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3)
            #expect(run.console.outputText.contains("(\(status))"), "\(run.console.outputText)")
            #expect(Self.pages(transport) == ["a", "b"].map(Self.address))
            let store = SuggestionStore(dataDirectory: data)
            #expect(try store.pageSizes().map(\.itemID) == ["a"])
            let next = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("b"): Self.sized, Self.address("c"): Self.sized,
            ])
            #expect(try await Self.run(data: data, transport: next).code == 0)
            #expect(Self.pages(next) == ["c", "b"].map(Self.address))
            #expect(try store.pageSizes().count == 3 && store.pageAttempts().isEmpty)
        }

        @Test func aBotWallStopsTheSource() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("b")])
            defer { Self.clean(data) }
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): .body(Data("<title>Access Denied</title>".utf8)),
            ])
            #expect(try await Self.run(data: data, transport: transport).code == 3)
            #expect(Self.pages(transport).count == 1)
        }

        /// One 429 waits as long as asked and goes on; the second, on any page, stops the source.
        @Test func aSecondThrottleStopsTheSource() async throws {
            let data = try await Self.dataDirectory(["a", "b", "c"].map { Self.product($0) })
            defer { Self.clean(data) }
            let throttled = StandInTransport.Stub.body(Data(), status: 429, headers: ["Retry-After": "90"])
            let transport = StandInTransport(sequences: [
                Self.robots: [Self.allowsAll], Self.address("a"): [throttled, Self.sized],
                Self.address("b"): [throttled], Self.address("c"): [Self.sized],
            ])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3)
            #expect(run.waits.contains(.seconds(90)), "\(run.waits)")
            #expect(Self.pages(transport) == ["a", "a", "b"].map(Self.address))
            #expect(try SuggestionStore(dataDirectory: data).pageSizes().map(\.itemID) == ["a"])
        }

        /// A page that leads to another product, to a list of products or to its own address without the variant gives
        /// none of the sizes it finds there.
        @Test func aRedirectTakesNoOtherProductsSize() async throws {
            let data = try await Self.dataDirectory([
                Self.product("next"), Self.product("list"), Self.product("kept"),
                Self.product("variant", page: Self.address("v") + "?variant=2"),
            ])
            defer { Self.clean(data) }
            func to(_ path: String) -> StandInTransport.Stub {
                .body(Data(), status: 302, headers: ["Location": "https://shop.example.com\(path)"])
            }
            func shown(_ record: String) -> StandInTransport.Stub {
                let size = "<h2>Dimensions</h2><p>84\"W x 36\"D x 30\"H</p>"
                let script = #"<script type="application/ld+json">\#(record)</script>"#
                return .body(Data("<title>Made-Up Page</title>\(script)\(size)".utf8))
            }
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("next"): to("/p/successor"),
                Self.address("successor"): shown(#"{"@type":"Product","name":"Made-Up Successor"}"#),
                Self.address("list"): to("/sofas"),
                "https://shop.example.com/sofas": shown(
                    #"{"@type":"ItemList","itemListElement":[{"@type":"Product","name":"Made-Up list"}]}"#),
                Self.address("kept"): to("/sofas/kept"),
                "https://shop.example.com/sofas/kept": shown(#"{"@type":"Product","name":"Another","sku":"kept"}"#),
                Self.address("v") + "?variant=2": to("/p/v"),
                Self.address("v"): shown(#"{"@type":"Product","name":"Made-Up variant"}"#),
            ])
            _ = try await Self.run(data: data, transport: transport)
            let store = SuggestionStore(dataDirectory: data)
            #expect(try store.pageSizes().map(\.itemID) == ["kept"])
            #expect(try store.pageAttempts().map(\.itemID) == ["list", "next", "variant"])
        }

        @Test func pagesThatAllLeadToOneOtherStopTheReading() async throws {
            let products = (1...8).map { Self.product("p\($0)") }
            let data = try await Self.dataDirectory(products)
            defer { Self.clean(data) }
            var stubs = [Self.robots: Self.allowsAll, "https://shop.example.com/visit": Self.html(nil)]
            for product in products {
                stubs[product.pageURL] = .body(Data(), status: 302, headers: ["Location": "/visit"])
            }
            let run = try await Self.run(data: data, transport: StandInTransport(stubs))
            #expect(run.code == 3 && run.console.outputText.contains("5 pages in a row led to the same other page"))
        }

        @Test func aThrottledPageComesLastNextTime() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("b")])
            defer { Self.clean(data) }
            let throttled = StandInTransport.Stub.body(
                Data(), status: 429, headers: ["Retry-After": "Fri, 01 Jan 2100 00:00:00 GMT"])
            let first = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): throttled])
            #expect(try await Self.run(data: data, transport: first).code == 3)
            #expect(Self.pages(first) == [Self.address("a")])
            let next = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): Self.sized, Self.address("b"): Self.sized,
            ])
            _ = try await Self.run(data: data, transport: next)
            #expect(Self.pages(next) == ["b", "a"].map(Self.address))
        }

        @Test func aStoreThatStopsAnsweringStopsTheReading() async throws {
            let data = try await Self.dataDirectory((1...8).map { Self.product("p\($0)") })
            defer { Self.clean(data) }
            let transport = StandInTransport([Self.robots: Self.allowsAll])
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 3 && Self.pages(transport).count == 5)
            #expect(run.console.outputText.contains("5 pages in a row did not load"), "\(run.console.outputText)")
        }

        // MARK: Resuming, interrupting and the running app

        @Test func aLimitStopsAndTheNextRunGoesOn() async throws {
            let data = try await Self.dataDirectory(["a", "b", "c"].map { Self.product($0) })
            defer { Self.clean(data) }
            var stubs = [Self.robots: Self.allowsAll]
            for id in ["a", "b", "c"] { stubs[Self.address(id)] = Self.sized }
            let first = try await Self.run(["--limit", "2"], data: data, transport: StandInTransport(stubs))
            #expect(first.code == 0 && first.console.outputText.contains("1 left"), "\(first.console.outputText)")
            let second = StandInTransport(stubs)
            _ = try await Self.run(data: data, transport: second)
            #expect(Self.pages(second) == [Self.address("c")])
            #expect(try SuggestionStore(dataDirectory: data).pageSizes().count == 3)
        }

        @Test func anInterruptKeepsWhatWasRead() async throws {
            let data = try await Self.dataDirectory(["a", "b", "c"].map { Self.product($0) })
            defer { Self.clean(data) }
            let base = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): Self.sized, Self.address("b"): .failure(.canceled),
            ])
            let transport = HookedTransport(base: base) { url in
                if url.absoluteString == Self.address("b") { withUnsafeCurrentTask { $0?.cancel() } }
            }
            let task = Task { try await Self.run(data: data, transport: transport) }
            let run = try await task.value
            #expect(run.code == 130 && run.console.outputText.contains("Status: interrupted."))
            let store = SuggestionStore(dataDirectory: data)
            #expect(try store.pageSizes().map(\.itemID) == ["a"] && store.pageAttempts().isEmpty)
        }

        /// The app reads a size of its own while a page is on its way: both are kept.
        @Test func aSizeTheAppReadsMeanwhileIsKept() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("app", source: "made-up")])
            defer { Self.clean(data) }
            let store = SuggestionStore(dataDirectory: data)
            let own = PageSizeRecord(
                source: "made-up", itemID: "app", productID: "app", width: 1, depth: 1, height: nil,
                pageURL: Self.address("app"), readAt: Self.now)
            let base = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): Self.sized])
            let transport = HookedTransport(base: base) { url in
                if url.absoluteString == Self.address("a") { _ = try? store.recordPageSize(own) }
            }
            _ = try await Self.run(data: data, transport: transport)
            #expect(try store.pageSizes().map(\.itemID) == ["a", "app"])
        }

        /// The app reads the very page on its way: its record stays, since a browser saw more of the page.
        @Test func theAppsOwnReadingOfThePageStays() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            let store = SuggestionStore(dataDirectory: data)
            let own = PageSizeRecord(
                source: Self.source, itemID: "a", productID: "a", width: 1, depth: 1, height: nil,
                pageURL: Self.address("a"), readAt: Self.now)
            let base = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): Self.sized])
            let transport = HookedTransport(base: base) { url in
                if url.absoluteString == Self.address("a") { _ = try? store.recordPageSize(own) }
            }
            _ = try await Self.run(data: data, transport: transport)
            #expect(try store.pageSizes() == [own])
        }

        @Test func aBusyPluginIsNotReadAndADamagedAttemptsFileIsForgotten() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            let store = SuggestionStore(dataDirectory: data)
            try Data("{".utf8).write(to: store.pageAttemptsFile)
            let lock = try PluginStore(dataDirectory: data).lockPlugin(Self.source)
            let refused = StandInTransport()
            #expect(try await Self.run(data: data, transport: refused).code == 1 && refused.requests.isEmpty)
            lock.release()
            let transport = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): Self.html(nil)])
            #expect(try await Self.run(data: data, transport: transport).code == 0)
            #expect(try store.pageAttempts().map(\.itemID) == ["a"])
        }

        /// A source removed while its page is on its way keeps nothing of it.
        @Test func aSourceRemovedMeanwhileKeepsNothing() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("b")])
            defer { Self.clean(data) }
            let store = SuggestionStore(dataDirectory: data)
            let base = StandInTransport([Self.robots: Self.allowsAll, Self.address("a"): Self.sized])
            let transport = HookedTransport(base: base) { url in
                if url.absoluteString == Self.address("a") { _ = try? store.removeSource(Self.source) }
            }
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 130 && run.console.outputText.contains("was removed meanwhile"))
            #expect(try store.pageSizes().isEmpty)
        }

        @Test func onlyOneReadsAtATime() async throws {
            let data = try await Self.dataDirectory([Self.product("a")])
            defer { Self.clean(data) }
            let hold = try #require(try SuggestionStore(dataDirectory: data).holdPageReading())
            defer { hold.release() }
            let transport = StandInTransport()
            let run = try await Self.run(data: data, transport: transport)
            #expect(run.code == 1 && transport.requests.isEmpty)
            #expect(run.console.errorText.contains("another `suggestions sizes` is running"))
        }

        /// Pages with no size go with their source and with their entry.
        @Test func attemptsGoWithTheirEntries() async throws {
            let data = try await Self.dataDirectory([Self.product("a"), Self.product("b")])
            defer { Self.clean(data) }
            let transport = StandInTransport([
                Self.robots: Self.allowsAll, Self.address("a"): Self.html(nil), Self.address("b"): Self.html(nil),
            ])
            _ = try await Self.run(data: data, transport: transport)
            let store = SuggestionStore(dataDirectory: data)
            #expect(try store.pageAttempts().count == 2)
            try store.updateProducts { $0.filter { $0.id != "a" } }
            #expect(try store.pageAttempts().map(\.itemID) == ["b"])
            _ = try store.removeSource(Self.source)
            #expect(try store.pageAttempts().isEmpty)
        }
    }
#endif
