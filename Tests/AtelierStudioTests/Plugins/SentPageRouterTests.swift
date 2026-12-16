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

        func route(_ pages: [SentPage]) -> [UUID: String] {
            SentPageRouter.route(
                pages, plugins: plugins, suggestions: suggestions,
                now: SentPageRouterTests.installed.addingTimeInterval(600))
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
                == "Not added to Example User Pages's catalog: the page was sent before the plugin was installed.")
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
}
