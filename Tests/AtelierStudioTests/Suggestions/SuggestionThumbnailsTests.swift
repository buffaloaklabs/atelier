import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Suggest…'s thumbnails (decisions 1010 to 1012): which photo may be loaded under a source's effective terms and its
/// plugin's policy, and the loader that fetches it into memory over a stand-in network.
@Suite("SuggestionThumbnails")
struct SuggestionThumbnailsTests {
    /// A source with the given terms, for the policy alone.
    struct TermsSource: SuggestionSource {
        var id: String
        var terms: SuggestionSourceTerms
        var fileExtensions: [String] { [] }
        func read(_ data: Data) -> FeedReadResult { FeedReadResult(records: [], problems: []) }
    }

    static func terms(show: Bool = true, access: CatalogTerms.AutomatedAccess = .feed) -> SuggestionSourceTerms {
        SuggestionSourceTerms(
            mayStoreProducts: true, mayKeepPhotos: false, mayShowInApp: show, refreshDays: nil,
            automatedAccess: access)
    }

    static func product(_ id: String, sources: [String], photo: String?) -> SuggestionProduct {
        var product = SuggestionMatcherTests.product(id)
        product.sources = sources.map { ProductSourceRef(source: $0, itemID: id) }
        product.photoURL = photo
        return product
    }

    static let registry = SourceRegistry(sources: [
        MadeUpFeedSource(),
        TermsSource(id: "example-shown", terms: terms()),
        TermsSource(id: "example-hidden", terms: terms(show: false)),
        TermsSource(id: "example-sent", terms: terms(access: .none)),
    ])

    private func request(
        _ product: SuggestionProduct, hosts: SuggestionThumbnailHosts = .declared(["img.example.com"]),
        scripted: Bool = false
    ) -> SuggestionThumbnailRequest? {
        SuggestionThumbnailPolicy.request(
            for: product, registry: Self.registry, hosts: { _ in hosts }, scripted: scripted)
    }

    // MARK: The policy

    @Test func aSourceWithNoManifestGetsNoThumbnailButInAScriptedLaunch() throws {
        let made = Self.product("a", sources: ["made-up"], photo: "https://img.example.com/made-up/MU-0001.jpg")
        // With no manifest there is no declared host policy, so the app asks nothing (decision 1011).
        #expect(request(made, hosts: .noPlugin) == nil)
        // A scripted launch's stand-in draws the made-up photo, reaching no network.
        let found = try #require(request(made, hosts: .noPlugin, scripted: true))
        #expect(found == SuggestionThumbnailRequest(productID: "a", url: found.url, source: "made-up"))
        #expect(found.url.absoluteString == "https://img.example.com/made-up/MU-0001.jpg")
        // The scripted exception is for a source with no manifest alone: a plugin's gate still holds.
        #expect(request(made, hosts: .declared(["other.example.com"]), scripted: true) == nil)
        #expect(request(made, hosts: .unverified, scripted: true) == nil)
    }

    @Test func aCatalogFilePlacedByHandGetsNoThumbnail() throws {
        let store = try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture")
        ])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.source(id: "example-furniture") != nil)
        let product = Self.product("h", sources: ["example-furniture"], photo: "https://img.example.com/h.jpg")
        let plugins = PluginStore(dataDirectory: store.root.deletingLastPathComponent())
        #expect(SuggestionThumbnailPolicy.requests(for: [product], registry: registry, plugins: plugins).isEmpty)
    }

    @Test func aPhotoNeedsShownTermsAutomatedAccessAndAWebAddress() {
        let https = "https://img.example.com/p.jpg"
        #expect(request(Self.product("a", sources: ["example-shown"], photo: https)) != nil)
        #expect(request(Self.product("a", sources: ["example-hidden"], photo: https)) == nil)
        // No automated access means no fetch, not even a photo's (decision 1001).
        #expect(request(Self.product("a", sources: ["example-sent"], photo: https)) == nil)
        #expect(request(Self.product("a", sources: ["not-installed"], photo: https)) == nil)
        #expect(request(Self.product("a", sources: ["example-shown"], photo: nil)) == nil)
        #expect(request(Self.product("a", sources: ["example-shown"], photo: "file:///etc/hosts")) == nil)
        #expect(request(Self.product("a", sources: ["example-shown"], photo: "not an address")) == nil)
    }

    @Test func thePhotoIsTheFirstSourcesAndItsTermsDecide() {
        let https = "https://img.example.com/p.jpg"
        // The photo is the first record's, so a shown second source does not admit a hidden first one's photo.
        #expect(request(Self.product("a", sources: ["example-hidden", "example-shown"], photo: https)) == nil)
        #expect(
            request(Self.product("a", sources: ["example-shown", "example-hidden"], photo: https))?.source
                == "example-shown")
    }

    @Test func aPluginsPhotoMustPassItsGate() {
        let product = { (photo: String) in Self.product("a", sources: ["example-shown"], photo: photo) }
        let declared = SuggestionThumbnailHosts.declared(["img.example.com"])
        #expect(request(product("https://img.example.com/p.jpg"), hosts: declared) != nil)
        #expect(request(product("https://IMG.example.com./p.jpg"), hosts: declared) != nil)
        // An undeclared host, plain http, an IP literal, credentials or another port: no request at all.
        #expect(request(product("https://cdn.example.net/p.jpg"), hosts: declared) == nil)
        #expect(request(product("http://img.example.com/p.jpg"), hosts: declared) == nil)
        #expect(request(product("https://192.0.2.4/p.jpg"), hosts: .declared(["192.0.2.4"])) == nil)
        #expect(request(product("https://user:pw@img.example.com/p.jpg"), hosts: declared) == nil)
        #expect(request(product("https://img.example.com:8443/p.jpg"), hosts: declared) == nil)
        #expect(request(product("https://img.example.com/p.jpg"), hosts: .unverified) == nil)
    }

    @Test func anInstalledPluginIsLookedUpByItsVerifiedManifest() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let mock = MockCatalogPlugin()
        try await mock.installAndRun(dataDirectory: data, scratch: scratch)
        let store = SuggestionStore(dataDirectory: data)
        let plugins = PluginStore(dataDirectory: data)
        let registry = SourceRegistry.loadInstalled(store: store)
        let declared = Self.product("p1", sources: [mock.id], photo: "https://\(mock.host)/photos/mc-1.jpg")
        let elsewhere = Self.product("p2", sources: [mock.id], photo: "https://cdn.example.net/mc-2.jpg")
        let made = Self.product("p3", sources: ["made-up"], photo: "https://img.example.com/made-up/MU-0001.jpg")
        var requests = SuggestionThumbnailPolicy.requests(
            for: [declared, elsewhere, made], registry: registry, plugins: plugins)
        #expect(Set(requests.keys) == ["p1"])
        #expect(requests["p1"]?.source == mock.id)
        #expect(
            Set(
                SuggestionThumbnailPolicy.requests(
                    for: [declared, elsewhere, made], registry: registry, plugins: plugins, scripted: true
                ).keys) == ["p1", "p3"])
        // A copy that no longer matches what the owner accepted gets no thumbnail.
        try plugins.updateTrust { $0.plugins[mock.id]?.treeSHA256 = String(repeating: "0", count: 64) }
        requests = SuggestionThumbnailPolicy.requests(
            for: [declared, elsewhere, made], registry: registry, plugins: plugins)
        #expect(requests.isEmpty)
    }

    // MARK: The loader

    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

    /// Every file under `folder`, for checking that a load writes nothing.
    static func files(in folder: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).map(\.path).sorted()
    }

    @Test func aPluginsThumbnailGoesThroughItsPhotoTransportIntoMemory() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let mock = MockCatalogPlugin()
        try await mock.installAndRun(dataDirectory: data, scratch: scratch)
        let photo = "https://\(mock.host)/photos/mc-1.jpg"
        let redirected = "https://\(mock.host)/photos/moved.jpg"
        let missing = "https://\(mock.host)/photos/missing.jpg"
        let huge = "https://\(mock.host)/photos/huge.jpg"
        let network = StandInTransport([
            photo: .body(Self.png),
            redirected: .body(Data(), status: 302, headers: ["Location": "https://cdn.example.net/moved.jpg"]),
            missing: .body(Data("no".utf8), status: 404),
            huge: .declaring(length: SuggestionThumbnailLoader.maximumBytes + 1),
            "https://cdn.example.net/moved.jpg": .body(Self.png),
        ])
        let sleeps = Mutex<[Duration]>([])
        let loader = SuggestionThumbnailLoader(
            base: network, plugins: PluginStore(dataDirectory: data),
            sleep: { duration in sleeps.withLock { $0.append(duration) } })
        let before = Self.files(in: data)
        func load(_ address: String) async -> Data? {
            await loader.load(SuggestionThumbnailRequest(productID: "p", url: URL(string: address)!, source: mock.id))
        }
        #expect(await load(photo) == Self.png)
        // A redirect off the declared hosts is refused before it is followed.
        #expect(await load(redirected) == nil)
        #expect(!network.requests.contains { $0.url.host == "cdn.example.net" })
        #expect(await load(missing) == nil)
        #expect(await load(huge) == nil)
        // Each request is reported, never followed, and capped at the smaller of the thumbnail's and the plugin's.
        let photoRequests = network.requests.filter { $0.url.host == mock.host && $0.url.path.hasPrefix("/photos") }
        #expect(photoRequests.allSatisfy { $0.redirects == .report })
        #expect(photoRequests.allSatisfy { ($0.maximumBytes ?? .max) <= SuggestionThumbnailLoader.maximumBytes })
        // One pacer spaces every thumbnail of the source, at the plugin's own rate: 10 a second.
        // The stand-in sleep returns at once, so each later slot waits one more interval: the first is one interval.
        let slept = sleeps.withLock { $0 }
        #expect(slept.first.map { $0 > .milliseconds(50) && $0 <= .milliseconds(100) } == true)
        #expect(Self.files(in: data) == before)
    }

    @Test func aChangedPluginLoadsNothingAndAsksNothing() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let mock = MockCatalogPlugin()
        try await mock.installAndRun(dataDirectory: data, scratch: scratch)
        let plugins = PluginStore(dataDirectory: data)
        try plugins.updateTrust { $0.plugins[mock.id]?.treeSHA256 = String(repeating: "0", count: 64) }
        let photo = "https://\(mock.host)/photos/mc-1.jpg"
        let network = StandInTransport([photo: .body(Self.png)])
        let loader = SuggestionThumbnailLoader(base: network, plugins: plugins, sleep: { _ in })
        #expect(
            await loader.load(SuggestionThumbnailRequest(productID: "p", url: URL(string: photo)!, source: mock.id))
                == nil)
        #expect(network.requests.isEmpty)
    }

    @Test func theLoaderFetchesNothingForASourceWithNoManifest() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        defer { try? FileManager.default.removeItem(at: data) }
        let photo = "https://img.example.com/made-up/MU-0001.jpg"
        let network = StandInTransport([photo: .body(Self.png)])
        let loader = SuggestionThumbnailLoader(
            base: network, plugins: PluginStore(dataDirectory: data), sleep: { _ in })
        #expect(
            await loader.load(SuggestionThumbnailRequest(productID: "p", url: URL(string: photo)!, source: "made-up"))
                == nil)
        #expect(network.requests.isEmpty)
        #expect(Self.files(in: data).isEmpty)
    }

    /// The words that would put a thumbnail on disk: a file write, a download to a file, a file manager or a URL cache.
    static let diskWords = [
        "write(" + "to", "download" + "(", "File" + "Manager", "URL" + "Cache", "Data" + "Directory",
    ]

    /// The thumbnail code fetches into memory and keeps nothing on disk (decision 1013).
    @Test func theThumbnailCodeWritesNothingToDisk() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/AtelierStudio/Suggestions/SuggestionThumbnails.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        #expect(Self.diskWords.filter { text.contains($0) } == [])
    }

    @Test func theStandInRecordsAndAnswers() async {
        let loader = StandInThumbnailLoader { url in url.host == "img.example.com" ? Self.png : nil }
        let shown = SuggestionThumbnailRequest(
            productID: "a", url: URL(string: "https://img.example.com/a.jpg")!, source: "made-up")
        let failing = SuggestionThumbnailRequest(
            productID: "b", url: URL(string: "https://other.example.com/b.jpg")!, source: "made-up")
        #expect(await loader.load(shown) == Self.png)
        #expect(await loader.load(failing) == nil)
        #expect(loader.requests == [shown, failing])
    }
}
