import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Pages the owner sends, routed to the plugin that reads its site's pages (decision 999), over the made-up
/// `Fixtures/plugins/example-user-pages`, in-memory secrets (`InMemoryPluginSecrets`) and a stand-in network
/// (`StandInTransport`) that nothing may call.
@Suite("SentPageRouter")
struct SentPageRouterTests {
    static let installed = Date(timeIntervalSince1970: 1_797_315_300)
    static let id = "example-user-pages"
    static var folder: URL { MadeUpPluginsTests.folder(id) }

    static var blocks: [String] {
        let html = (try? String(contentsOf: folder.appending(path: "tests/basic/page.html"), encoding: .utf8)) ?? ""
        return JSONLDExtractor.blocks(in: html)
    }

    static func page(_ path: String = "/p/up-7", host: String = "pages.example.com", jsonLD: [String] = blocks)
        -> ProductPage
    {
        ProductPage(finalURL: "https://\(host)\(path)", title: "Example Sent Armchair", jsonLD: jsonLD)
    }

    struct Rig {
        var data: URL
        var plugins: PluginStore
        var suggestions: SuggestionStore

        init() throws {
            data = try pluginTestFolder("sent-pages")
            plugins = PluginStore(dataDirectory: data)
            suggestions = SuggestionStore(dataDirectory: data)
        }

        func install(_ folder: URL = SentPageRouterTests.folder) async throws {
            let installer = PluginInstaller(
                store: plugins, fetcher: StandInSourceFetcher(), now: { SentPageRouterTests.installed })
            _ = try installer.accept(try await installer.prepare(.folder(folder)))
        }

        func route(_ pages: [SentPage], at now: Date = SentPageRouterTests.installed.addingTimeInterval(600))
            -> [UUID: String]
        {
            SentPageRouter.route(pages, plugins: plugins, suggestions: suggestions, now: now)
        }

        func newestCatalog() throws -> CatalogReadResult {
            let file = try #require(
                SourceRegistry.newestCatalogFile(in: suggestions.sourceFolder(SentPageRouterTests.id)))
            return CatalogReader.read(try Data(contentsOf: file), expectedSource: SentPageRouterTests.id)
        }

        func clean() {
            for id in plugins.installedIDs() { try? plugins.remove(id) }
            try? FileManager.default.removeItem(at: data)
        }
    }

    static func sent(_ page: ProductPage = page(), after seconds: TimeInterval = 60) -> SentPage {
        SentPage(id: UUID(), page: page, sentAt: installed.addingTimeInterval(seconds))
    }

    @Test func theFixtureChecksCleanAndIsMadeUp() throws {
        let report = PluginCheck.run(folder: Self.folder)
        #expect(report.manifestError == nil && report.findings.isEmpty, "\(report.findings)")
        #expect(report.cases.count == 1 && report.cases.allSatisfy { $0.compared && $0.difference == nil })
        let manifest = try PluginManifest.read(Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        #expect(
            manifest.license == "Apache-2.0 OR MIT" && manifest.network.hosts.allSatisfy { $0.hasSuffix("example.com") }
        )
        #expect(manifest.terms.automatedAccess == .none && manifest.feed?.pages?.from == .user)
    }

    @Test func aSentPageIsAddedToTheCatalogAndIndexedWithNoRequest() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let first = Self.sent()
        #expect(rig.route([first]) == [first.id: "Added to Example User Pages's catalog."])
        let file = try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id)))
        let catalog = CatalogReader.read(try Data(contentsOf: file), expectedSource: Self.id)
        #expect(catalog.header?.complete == false && catalog.products.map(\.itemID) == ["UP-7"])
        #expect(catalog.products.first?.evidence == ["material": "Oak, wool", "color": "Moss"])
        #expect(catalog.products.first?.pageURL == "https://pages.example.com/p/up-7")
        let product = try #require(try rig.suggestions.products().first)
        let entry = try #require(product.sources.first)
        #expect(entry.source == Self.id && entry.fetchedAt == first.sentAt)
        #expect(entry.expiresAt == first.sentAt.addingTimeInterval(30 * 86_400))
        // A second page is merged; nothing is dropped.
        var other = Self.blocks[0].replacingOccurrences(of: "UP-7", with: "UP-8")
        other = other.replacingOccurrences(of: "Example Sent Armchair", with: "Example Sent Ottoman")
        let second = Self.sent(Self.page("/p/up-8", jsonLD: [other]), after: 120)
        #expect(rig.route([second])[second.id] == "Added to Example User Pages's catalog.")
        let newest = try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id)))
        let both = CatalogReader.read(try Data(contentsOf: newest), expectedSource: Self.id).products
        #expect(Set(both.map(\.itemID)) == ["UP-7", "UP-8"])
        #expect(try rig.suggestions.products().count == 2)
    }

    @Test func noRequestIsEverMadeForASentPagesPlugin() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        _ = rig.route([Self.sent()])
        let transport = StandInTransport()
        let runner = PluginRunner(
            store: rig.suggestions, plugins: rig.plugins, transport: transport, secrets: InMemoryPluginSecrets(),
            now: { Self.installed }, sleep: { _ in })
        await #expect(throws: PluginRunError.sentPagesOnly(Self.id)) { try await runner.run(Self.id) }
        #expect(transport.requests.isEmpty)
        // The router is given no transport at all, and names none.
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appending(path: "Sources/AtelierStudio/Plugins/SentPageRouter.swift"), encoding: .utf8)
        for word in ["HTTPTransport", "HTTPRequest", "URLSession", "PolicedTransport", "Transport("] {
            #expect(!source.contains(word), "\(word)")
        }
        let summary = try #require(
            try PluginSummary.read(store: rig.plugins, suggestions: rig.suggestions, secrets: nil, now: Self.installed)
                .first)
        if case .cannot = PluginRefresh.verdict(summary, now: Self.installed, all: true) {
        } else {
            Issue.record("refresh would run a sent pages plugin")
        }
        #expect(summary.kindWords.hasPrefix("Pages you send"))
    }

    @Test func whyAPageWasNotAdded() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let early = Self.sent(after: -60)
        let empty = Self.sent(Self.page(jsonLD: []))
        let elsewhere = Self.sent(Self.page(host: "shop.example.com"))
        let notes = rig.route([early, empty, elsewhere])
        #expect(
            notes[early.id]
                == "Not added to Example User Pages's catalog: the page was sent before the plugin read this site's pages."
        )
        #expect(notes[empty.id] == "Not added to Example User Pages's catalog: the page has no product record.")
        #expect(notes[elsewhere.id] == nil)
        // A run or an update holding the plugin's lock.
        let held = try rig.plugins.lockPlugin(Self.id)
        let busy = Self.sent()
        #expect(rig.route([busy])[busy.id]?.contains("under way") == true)
        held.release()
        // Terms tightened to keep nothing.
        try rig.plugins.updateTrust { $0.plugins[Self.id]?.tightenings = TermsTightenings(storeProducts: false) }
        let kept = Self.sent()
        #expect(
            rig.route([kept])[kept.id] == "Not added to Example User Pages's catalog: its terms do not keep products.")
        #expect(try rig.suggestions.products().isEmpty)
    }

    @Test func aChangedCopyIsNotRouted() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let installed = rig.plugins.folder(Self.id)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: installed.path)
        try Data("changed\n".utf8).write(to: installed.appending(path: "extra.txt"))
        let page = Self.sent()
        #expect(
            rig.route([page])[page.id] == "Not added to Example User Pages's catalog: it changed since you accepted it."
        )
    }

    @Test func twoPluginsReadingOneSiteGetNeither() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let scratch = try pluginTestFolder("sent-pages-second")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var manifest = try PluginManifest.read(Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        manifest.id = "example-more-pages"
        manifest.name = "Example More Pages"
        try await rig.install(try writeMadeUpPlugin(in: scratch, named: manifest.id, manifest: manifest))
        let page = Self.sent()
        #expect(
            rig.route([page])[page.id]
                == "Not added to a catalog: Example More Pages and Example User Pages both read pages from pages.example.com."
        )
        #expect(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id)) == nil)
        let rows = try PluginSummary.read(
            store: rig.plugins, suggestions: rig.suggestions, secrets: nil, now: Self.installed)
        let row = try #require(rows.first { $0.id == Self.id })
        #expect(
            row.sharedPageHostWords.contains {
                $0 == "Pages you send from pages.example.com go to no catalog: Example More Pages reads them too."
            })
    }

    @Test func theWaitingListShowsWhatBecameOfASentPage() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let inbox = rig.data.appending(path: "inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let queue = ListingQueue(
            inbox: inbox, queue: rig.data.appending(path: "catalog/queue", directoryHint: .isDirectory))
        let store = WaitingListingStore(
            queue: queue,
            route: { pages, _ in
                SentPageRouter.route(
                    pages, plugins: rig.plugins, suggestions: rig.suggestions,
                    now: Self.installed.addingTimeInterval(600))
            })
        // Sent before the plugin was installed and already waiting: never routed.
        let before = QueuedProductPage(sentAt: Self.installed.addingTimeInterval(-60), page: Self.page("/p/early"))
        try ListingQueue.write(try ListingQueue.encode(before), to: inbox.appending(path: before.fileName))
        _ = await store.refresh()
        try await rig.install()
        let after = QueuedProductPage(sentAt: Self.installed.addingTimeInterval(60), page: Self.page())
        try ListingQueue.write(try ListingQueue.encode(after), to: inbox.appending(path: after.fileName))
        let snapshot = await store.refresh()
        #expect(snapshot.items.first { $0.id == after.id }?.catalogNote == "Added to Example User Pages's catalog.")
        #expect(snapshot.items.first { $0.id == before.id }?.catalogNote == nil)
        // The note outlives the store's memory, and goes with the page.
        let fresh = WaitingListingStore(queue: queue)
        #expect(await fresh.refresh().items.first { $0.id == after.id }?.catalogNote != nil)
        _ = await fresh.remove([after.id])
        #expect(
            !FileManager.default.fileExists(
                atPath: queue.queue.appending(path: "routing/\(after.id.uuidString).txt").path))
    }

    // MARK: The final review (decisions 1002 and 1003)

    static let day = 86_400.0

    static var ottoman: [String] {
        [
            blocks[0].replacingOccurrences(of: "UP-7", with: "UP-8")
                .replacingOccurrences(of: "Example Sent Armchair", with: "Example Sent Ottoman")
        ]
    }

    @Test func aQueryOrFragmentNeverReachesTheCatalog() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let noSKU = Self.blocks[0].replacingOccurrences(of: "\"sku\": \"UP-7\", ", with: "")
        let page = Self.sent(
            Self.page("/p/up-7/?session=tok_9f8e7d6c&email=owner%40example.com#reviews", jsonLD: [noSKU]))
        #expect(rig.route([page])[page.id] == "Added to Example User Pages's catalog.")
        let product = try #require(try rig.newestCatalog().products.first)
        #expect(product.pageURL == "https://pages.example.com/p/up-7" && product.itemID == product.pageURL)
        let catalog = try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id)))
        for file in [catalog, rig.suggestions.productsFile] {
            let text = try String(contentsOf: file, encoding: .utf8)
            for secret in ["session", "tok_9f8e7d6c", "owner", "reviews"] {
                #expect(!text.contains(secret), "\(secret)")
            }
        }
        // The same page with other tracking is the same product.
        let again = Self.sent(Self.page("/p/up-7?utm_source=made-up", jsonLD: [noSKU]), after: 90)
        _ = rig.route([again])
        #expect(try rig.newestCatalog().products.count == 1)
    }

    /// The fixture's product node with no SKU and `url` set to `address`, a made-up address.
    static func node(url address: String) -> String {
        blocks[0].replacingOccurrences(of: "\"sku\": \"UP-7\", ", with: "\"url\": \"\(address)\", ")
    }

    @Test func theProductNodesOwnAddressOnThePagesHostIsItsIdentity() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        // A site that tells products apart only by the query: the node states each product's own address.
        let page = Self.sent(
            Self.page(
                "/item?id=7&session=tok_9f8e7d6c",
                jsonLD: [Self.node(url: "https://pages.example.com/products/up-7-moss/?ref=made-up#top")]))
        #expect(rig.route([page])[page.id] == "Added to Example User Pages's catalog.")
        let product = try #require(try rig.newestCatalog().products.first)
        #expect(product.pageURL == "https://pages.example.com/products/up-7-moss")
        #expect(product.itemID == product.pageURL)
        let indexed = try #require(try rig.suggestions.products().first)
        #expect(indexed.pageURL == "https://pages.example.com/products/up-7-moss")
        // A second product on the same page address, with its own node address, is another product.
        let other = Self.sent(
            Self.page("/item?id=8", jsonLD: [Self.node(url: "/products/up-8-rust")]), after: 90)
        _ = rig.route([other])
        #expect(
            Set(try rig.newestCatalog().products.map(\.itemID)) == [
                "https://pages.example.com/products/up-7-moss", "https://pages.example.com/products/up-8-rust",
            ])
        for file in [
            try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id))),
            rig.suggestions.productsFile,
        ] {
            let text = try String(contentsOf: file, encoding: .utf8)
            for secret in ["session", "tok_9f8e7d6c", "ref=", "#top"] { #expect(!text.contains(secret), "\(secret)") }
        }
    }

    @Test(arguments: [
        "https://img.example.com/products/up-7",  // another host
        "http://pages.example.com/products/up-7",  // not https
        "https://pages.example.com:8443/products/up-7",  // another port
        "https://user:pass@pages.example.com.evil.example/products/up-7",  // a lookalike host
        "mailto:someone@example.com",  // not a web address
    ])
    func aNodeAddressElsewhereKeepsThePagesCanonicalAddress(_ address: String) throws {
        let manifest = try PluginManifest.read(Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        let reading = SentPageReader.read(
            jsonLD: [Self.node(url: address)],
            pageURL: try #require(URL(string: "https://pages.example.com/p/up-7?x=1")),
            manifest: manifest, fetchedAt: Self.installed)
        guard case .product(let product) = reading else {
            Issue.record("expected a product, got \(reading)")
            return
        }
        #expect(product.pageURL == "https://pages.example.com/p/up-7" && product.itemID == product.pageURL)
    }

    @Test func aPurgedProductIsNotCarriedForwardAndNothingIsRestampedFresh() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let first = Self.sent()
        _ = rig.route([first], at: first.sentAt)
        // Refreshed within 30 days, removed within 7: past its grace on day 37, purged on day 40.
        let day40 = first.sentAt.addingTimeInterval(40 * Self.day)
        _ = try rig.suggestions.purgeExpired(
            now: day40, registry: SourceRegistry.loadInstalled(store: rig.suggestions))
        #expect(try rig.suggestions.products().isEmpty)
        let second = Self.sent(Self.page("/p/up-8", jsonLD: Self.ottoman), after: 42 * Self.day)
        _ = rig.route([second], at: second.sentAt)
        let catalog = try rig.newestCatalog()
        #expect(catalog.products.map(\.itemID) == ["UP-8"])
        #expect(catalog.header?.fetchedAt == second.sentAt)
    }

    @Test func theHeaderCarriesTheOldestSendSoIndexingNeverRestampsLater() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let first = Self.sent()
        _ = rig.route([first], at: first.sentAt.addingTimeInterval(7 * Self.day))
        let second = Self.sent(Self.page("/p/up-8", jsonLD: Self.ottoman), after: 10 * Self.day)
        _ = rig.route([second], at: second.sentAt.addingTimeInterval(Self.day))
        let catalog = try rig.newestCatalog()
        #expect(Set(catalog.products.map(\.itemID)) == ["UP-7", "UP-8"])
        let header = try #require(catalog.header?.fetchedAt)
        #expect(header == first.sentAt)
        // `suggestions index` stamps every record with the header's time: never later than any entry's own.
        for product in try rig.suggestions.products() {
            for entry in product.sources { #expect(header <= (entry.fetchedAt ?? .distantPast)) }
        }
    }

    @Test func onlyFeedURLsExactHostIsClaimed() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let lookalikes = [
            "pages.example.com.evil.example", "sub.pages.example.com", "xpages.example.com", "img.example.com",
        ].map { Self.sent(Self.page(host: $0)) }
        #expect(rig.route(lookalikes).isEmpty)
        #expect(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(Self.id)) == nil)
        let upper = Self.sent(Self.page(host: "PAGES.Example.com"))
        #expect(rig.route([upper])[upper.id] == "Added to Example User Pages's catalog.")
    }

    @Test func aProgramPluginNeverGetsASentPage() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let scratch = try pluginTestFolder("sent-pages-program")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let program = ProgramFixture.manifest {
            $0.network.hosts = ["pages.example.com"]
            $0.program?.feeds = ["https://pages.example.com/v1/items"]
        }
        let folder = try writeMadeUpPlugin(
            in: scratch, named: program.id, manifest: program, extra: ["bin/plugin": "#!/bin/sh\nexit 0\n"])
        let installer = PluginInstaller(
            store: rig.plugins, fetcher: StandInSourceFetcher(), now: { Self.installed },
            programs: StandInProgramHost())
        _ = try installer.accept(try await installer.prepare(.folder(folder)))
        #expect(SentPageRouter.claim(of: program) == nil)
        let page = Self.sent()
        #expect(rig.route([page])[page.id] == "Added to Example User Pages's catalog.")
        #expect(!FileManager.default.fileExists(atPath: rig.suggestions.sourceFolder(program.id).path))
    }

    @Test func aPluginThatBecomesAReaderOnUpdateGetsOnlyLaterPages() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let scratch = try pluginTestFolder("sent-pages-update")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var feed = try PluginManifest.read(Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        feed.terms.automatedAccess = .feed
        feed.network.maxRecords = 100
        feed.feed = PluginFeed(
            url: "https://pages.example.com/feed.csv", format: .csv,
            fields: ["itemID": .column("id"), "name": .column("title"), "pageURL": .column("link")])
        try await rig.install(try writeMadeUpPlugin(in: scratch, named: Self.id, manifest: feed))
        #expect(try rig.plugins.readTrust().plugins[Self.id]?.pageReaderSince == nil)
        let updatedAt = Self.installed.addingTimeInterval(Self.day)
        let updater = PluginUpdater(
            store: rig.plugins, fetcher: StandInSourceFetcher(), now: { updatedAt },
            secrets: InMemoryPluginSecrets(), suggestionStore: rig.suggestions)
        _ = try updater.accept(try await updater.prepare(id: Self.id, from: .folder(Self.folder)))
        #expect(try rig.plugins.readTrust().plugins[Self.id]?.pageReaderSince == updatedAt)
        let inFlight = Self.sent(after: 60)
        let later = Self.sent(after: Self.day + 60)
        let notes = rig.route([inFlight, later], at: updatedAt.addingTimeInterval(600))
        #expect(notes[inFlight.id]?.contains("sent before the plugin read this site's pages") == true)
        #expect(notes[later.id] == "Added to Example User Pages's catalog.")
        // An update that keeps it the same site's reader keeps when it became one.
        var next = try PluginManifest.read(Data(contentsOf: Self.folder.appending(path: "plugin.json")))
        next.version = "1.1.0"
        let nextFolder = try writeMadeUpPlugin(in: scratch, named: "next", manifest: next)
        let again = PluginUpdater(
            store: rig.plugins, fetcher: StandInSourceFetcher(), now: { updatedAt.addingTimeInterval(Self.day) },
            secrets: InMemoryPluginSecrets(), suggestionStore: rig.suggestions)
        _ = try again.accept(try await again.prepare(id: Self.id, from: .folder(nextFolder)))
        #expect(try rig.plugins.readTrust().plugins[Self.id]?.pageReaderSince == updatedAt)
    }

    @Test func anOlderSendOfTheSameAddressTakesItsNoteWithIt() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install()
        let inbox = rig.data.appending(path: "inbox", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let queue = ListingQueue(
            inbox: inbox, queue: rig.data.appending(path: "catalog/queue", directoryHint: .isDirectory))
        let plugins = rig.plugins
        let suggestions = rig.suggestions
        let store = WaitingListingStore(
            queue: queue,
            route: { pages, now in SentPageRouter.route(pages, plugins: plugins, suggestions: suggestions, now: now) },
            now: { Self.installed.addingTimeInterval(600) })
        let older = QueuedProductPage(sentAt: Self.installed.addingTimeInterval(60), page: Self.page())
        try ListingQueue.write(try ListingQueue.encode(older), to: inbox.appending(path: older.fileName))
        _ = await store.refresh()
        let notes = queue.queue.appending(path: "routing", directoryHint: .isDirectory)
        #expect(FileManager.default.fileExists(atPath: notes.appending(path: "\(older.id.uuidString).txt").path))
        let newer = QueuedProductPage(sentAt: Self.installed.addingTimeInterval(120), page: Self.page())
        try ListingQueue.write(try ListingQueue.encode(newer), to: inbox.appending(path: newer.fileName))
        let snapshot = await store.refresh()
        #expect(snapshot.items.map(\.id) == [newer.id])
        #expect(!FileManager.default.fileExists(atPath: notes.appending(path: "\(older.id.uuidString).txt").path))
    }
}
