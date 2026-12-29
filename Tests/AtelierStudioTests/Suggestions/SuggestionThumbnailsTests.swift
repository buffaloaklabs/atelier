import AtelierCore
import AtelierPluginTestSupport
import AtelierTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Suggest…'s thumbnails (decisions 1010 to 1012 and 1016 to 1020): which photo may be loaded under a source's effective
/// terms and its plugin's policy, and the loader that fetches it into memory over a stand-in network.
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

    static let now = Date(timeIntervalSince1970: 1_797_400_000)

    static func product(
        _ id: String, sources: [String], photo: String?, expiresAt: Date? = nil
    ) -> SuggestionProduct {
        var product = SuggestionMatcherTests.product(id)
        product.sources = sources.map { ProductSourceRef(source: $0, itemID: id, expiresAt: expiresAt) }
        product.photoURL = photo
        return product
    }

    static let registry = SourceRegistry(sources: [
        MadeUpFeedSource(),
        TermsSource(id: "example-shown", terms: terms()),
        TermsSource(id: "example-crawled", terms: terms(access: .allowed)),
        TermsSource(id: "example-hidden", terms: terms(show: false)),
        TermsSource(id: "example-sent", terms: terms(access: .none)),
    ])

    private func request(
        _ product: SuggestionProduct, hosts: SuggestionThumbnailHosts = .declared(["img.example.com"]),
        scripted: Bool = false
    ) -> SuggestionThumbnailRequest? {
        SuggestionThumbnailPolicy.request(
            for: product, registry: Self.registry, now: Self.now, hosts: { _ in hosts }, scripted: scripted)
    }

    /// A data directory with the mock plugin installed and run, and a scratch folder; the caller removes both.
    static func installedMock(
        _ mock: MockCatalogPlugin = MockCatalogPlugin()
    ) async throws -> (data: URL, scratch: URL) {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        try await mock.installAndRun(dataDirectory: data, scratch: scratch)
        return (data, scratch)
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
        let hosts = SuggestionThumbnailHostLookup(
            plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent()))
        #expect(
            SuggestionThumbnailPolicy.requests(for: [product], registry: registry, now: Self.now, hosts: hosts)
                .isEmpty)
    }

    @Test func aPhotoNeedsShownTermsAutomatedAccessAndAWebAddress() {
        let https = "https://img.example.com/p.jpg"
        #expect(request(Self.product("a", sources: ["example-shown"], photo: https)) != nil)
        #expect(request(Self.product("a", sources: ["example-crawled"], photo: https)) != nil)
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

    @Test func anOutOfDateProductKeepsItsThumbnail() {
        let https = "https://img.example.com/p.jpg"
        let expired = Self.product("a", sources: ["example-shown"], photo: https, expiresAt: Self.now)
        let current = Self.product(
            "b", sources: ["example-shown"], photo: https, expiresAt: Self.now.addingTimeInterval(60))
        #expect(request(expired) != nil)
        #expect(request(current) != nil)
    }

    @Test func thePhotoGoesWithTheFirstSourceWhenItIsDropped() {
        let first = FeedRecord.madeUp(source: "example-a", itemID: "A-1", photo: "https://img.example.com/a.jpg")
        let second = FeedRecord.madeUp(source: "example-b", itemID: "B-1", photo: "https://img.example.net/b.jpg")
        var products = SuggestionNormalizer.normalize([first], source: "example-a", into: [], seenAt: Self.now)
        products = SuggestionNormalizer.normalize([second], source: "example-b", into: products, seenAt: Self.now)
        #expect(products.count == 1 && products[0].photoURL == "https://img.example.com/a.jpg")
        // A complete pass of the first source without the item drops its entry, and its photo with it.
        products = SuggestionNormalizer.normalize([], source: "example-a", into: products, seenAt: Self.now)
        #expect(products.count == 1 && products[0].sources.map(\.source) == ["example-b"])
        #expect(products[0].photoURL == nil)
        // The second source's own photo arrives with its next pass.
        products = SuggestionNormalizer.normalize([second], source: "example-b", into: products, seenAt: Self.now)
        #expect(products[0].photoURL == "https://img.example.net/b.jpg")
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
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let registry = SourceRegistry.loadInstalled(store: SuggestionStore(dataDirectory: data))
        let declared = Self.product("p1", sources: [mock.id], photo: "https://\(mock.host)/photos/mc-1.jpg")
        let elsewhere = Self.product("p2", sources: [mock.id], photo: "https://cdn.example.net/mc-2.jpg")
        let made = Self.product("p3", sources: ["made-up"], photo: "https://img.example.com/made-up/MU-0001.jpg")
        let all = [declared, elsewhere, made]
        func requests(scripted: Bool = false) -> [String: SuggestionThumbnailRequest] {
            SuggestionThumbnailPolicy.requests(
                for: all, registry: registry, now: Self.now, hosts: SuggestionThumbnailHostLookup(plugins: plugins),
                scripted: scripted)
        }
        #expect(Set(requests().keys) == ["p1"])
        #expect(requests()["p1"]?.source == mock.id)
        #expect(Set(requests(scripted: true).keys) == ["p1", "p3"])
        // One lookup serves a sheet's life: a tree changed after it looked is caught by the loader instead.
        let lookup = SuggestionThumbnailHostLookup(plugins: plugins)
        #expect(lookup.hosts(of: mock.id) == .declared([mock.host]))
        // A copy that no longer matches what the owner accepted gets no thumbnail.
        try plugins.updateTrust { $0.plugins[mock.id]?.treeSHA256 = String(repeating: "0", count: 64) }
        #expect(requests().isEmpty)
        #expect(lookup.hosts(of: mock.id) == .declared([mock.host]))
    }

    @Test func anUnreadableTrustFileFailsClosed() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        try Data("not json".utf8).write(to: data.appending(path: "plugins/trust.json"))
        let lookup = SuggestionThumbnailHostLookup(plugins: plugins)
        #expect(lookup.hosts(of: mock.id) == .unverified)
        #expect(lookup.hosts(of: "made-up") == .noPlugin)
    }

    // MARK: The loader

    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])

    /// Every file under `folder`, for checking that a load writes nothing.
    static func files(in folder: URL) -> [String] {
        let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (enumerator?.allObjects as? [URL] ?? []).map(\.path).sorted()
    }

    static func request(_ address: String, source: String = "mock-catalog") -> SuggestionThumbnailRequest {
        SuggestionThumbnailRequest(productID: "p", url: URL(string: address)!, source: source)
    }

    @Test func aPluginsThumbnailGoesThroughItsPhotoTransportIntoMemory() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let photo = "https://\(mock.host)/photos/mc-1.jpg"
        let redirected = "https://\(mock.host)/photos/moved.jpg"
        let staying = "https://\(mock.host)/photos/renamed.jpg"
        let missing = "https://\(mock.host)/photos/missing.jpg"
        let huge = "https://\(mock.host)/photos/huge.jpg"
        let overPlugin = "https://\(mock.host)/photos/over-plugin.jpg"
        let lost = "https://\(mock.host)/photos/lost.jpg"
        let network = StandInTransport([
            photo: .body(Self.png),
            redirected: .body(Data(), status: 302, headers: ["Location": "https://cdn.example.net/moved.jpg"]),
            staying: .body(Data(), status: 301, headers: ["Location": "/photos/mc-1.jpg"]),
            missing: .body(Data("no".utf8), status: 404),
            huge: .declaring(length: SuggestionThumbnailLoader.maximumBytes + 1),
            // Under the thumbnail's 5 MB but over the plugin's own 1 MB.
            overPlugin: .body(Data(count: 1_500_000)),
            lost: .failure(.timedOut),
            "https://cdn.example.net/moved.jpg": .body(Self.png),
        ])
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in })
        let before = Self.files(in: data)
        #expect(await loader.load(Self.request(photo)) == .loaded(Self.png))
        // A redirect off the declared hosts is refused before it is followed; one that stays on them is followed.
        #expect(await loader.load(Self.request(redirected)) == .failed)
        #expect(!network.requests.contains { $0.url.host == "cdn.example.net" })
        #expect(await loader.load(Self.request(staying)) == .loaded(Self.png))
        #expect(await loader.load(Self.request(missing)) == .failed)
        #expect(await loader.load(Self.request(huge)) == .failed)
        #expect(await loader.load(Self.request(overPlugin)) == .failed)
        // A request that went out and got no answer is a failure.
        #expect(await loader.load(Self.request(lost)) == .failed)
        // A refusal by the gate before any request goes out is a failure too, not `notTried`.
        #expect(await loader.load(Self.request("https://cdn.example.net/first.jpg")) == .failed)
        // Each request is reported, never followed, and capped at the smaller of the thumbnail's and the plugin's.
        let photoRequests = network.requests.filter { $0.url.host == mock.host && $0.url.path.hasPrefix("/photos") }
        #expect(photoRequests.allSatisfy { $0.redirects == .report })
        #expect(photoRequests.allSatisfy { ($0.maximumBytes ?? .max) <= 1_000_000 })
        #expect(Self.files(in: data) == before)
    }

    @Test func oneSourcesThumbnailsAreSpacedAtItsRate() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let addresses = (1...4).map { "https://\(mock.host)/photos/\($0).jpg" }
        let network = StandInTransport(Dictionary(uniqueKeysWithValues: addresses.map { ($0, .body(Self.png)) }))
        let clock = GatedClock()
        let loader = SuggestionThumbnailLoader(
            base: network, dataDirectory: data, now: { clock.now }, sleep: { try await clock.sleep($0) })
        for address in addresses { #expect(await loader.load(Self.request(address)) == .loaded(Self.png)) }
        // Three waits after the first, each one interval of the plugin's 10 a second.
        #expect(clock.sleeps == [.milliseconds(100), .milliseconds(100), .milliseconds(100)])
    }

    /// Decision 1790: a run and two sheets' photos over one `PluginPacers` keep to the plugin's rate together; each
    /// paced alone, the photo after a run waits for nothing.
    @Test func aRunAndEverySheetsPhotosShareThePluginsRate() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let photo = "https://\(mock.host)/photos/1.jpg"
        for (minutes, shared) in [(1.0, true), (2.0, false)] {
            let ranAt = Self.now.addingTimeInterval(60 * minutes)
            let clock = GatedClock()
            let pacers = PluginPacers(now: { clock.now }, sleep: { try await clock.sleep($0) })
            let runner = PluginRunner(
                store: SuggestionStore(dataDirectory: data), plugins: PluginStore(dataDirectory: data),
                transport: mock.transport(), secrets: InMemoryPluginSecrets(), now: { ranAt }, sleep: { _ in },
                pacers: pacers)
            _ = try await runner.run(mock.id)
            let afterRun = clock.sleeps.count
            for _ in 1...2 {
                let loader = SuggestionThumbnailLoader(
                    base: StandInTransport([photo: .body(Self.png)]), dataDirectory: data,
                    pacers: shared ? pacers : nil, now: { clock.now }, sleep: { try await clock.sleep($0) })
                #expect(await loader.load(Self.request(photo)) == .loaded(Self.png))
            }
            #expect(
                Array(clock.sleeps.dropFirst(afterRun)) == (shared ? [.milliseconds(100), .milliseconds(100)] : []))
        }
    }

    @Test func canceledLoadsGiveTheirTurnsBack() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let addresses = (0...60).map { "https://\(mock.host)/photos/\($0).jpg" }
        let network = StandInTransport(Dictionary(uniqueKeysWithValues: addresses.map { ($0, .body(Self.png)) }))
        let clock = GatedClock()
        let loader = SuggestionThumbnailLoader(
            base: network, dataDirectory: data, now: { clock.now }, sleep: { try await clock.sleep($0) })
        // The first load takes the pacer's first turn; sixty more line up behind it, each waiting at the shut clock
        // for its turn, and are canceled, as rows flicked past are.
        #expect(await loader.load(Self.request(addresses[0])) == .loaded(Self.png))
        clock.shut()
        let flicked = addresses.dropFirst().map { url in Task { await loader.load(Self.request(url)) } }
        try await Wait.until("every flicked photo to wait its turn") { clock.waitingCount >= flicked.count }
        #expect(clock.sleeps.max() == .seconds(6))
        for task in flicked { task.cancel() }
        for task in flicked { #expect(await task.value == .notTried) }
        #expect(network.requests.count == 1)
        // The row now on screen waits one turn, not sixty-one.
        clock.open()
        #expect(await loader.load(Self.request(addresses[0])) == .loaded(Self.png))
        #expect(clock.sleeps.last == .milliseconds(100))
        #expect(network.requests.count == 2)
    }

    @Test func aLoadCanceledBeforeItRunsSendsNothing() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let network = StandInTransport(["https://\(mock.host)/photos/1.jpg": .body(Self.png)])
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in })
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await loader.load(Self.request("https://\(mock.host)/photos/1.jpg"))
        }
        #expect(await task.value == .notTried)
        #expect(network.requests.isEmpty)
    }

    @Test func timeRunningOutInLineIsNotAFailure() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let address = { (index: Int) in "https://\(mock.host)/photos/\(index).jpg" }
        let network = StandInTransport([address(1): .body(Self.png), address(2): .body(Self.png)])
        struct OutOfTime: Error {}
        // The pacer's wait gives up before the second load's turn comes: no request goes out for it.
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in throw OutOfTime() })
        #expect(await loader.load(Self.request(address(1))) == .loaded(Self.png))
        #expect(await loader.load(Self.request(address(2))) == .notTried)
        #expect(network.requests.map(\.url.absoluteString) == [address(1)])
    }

    @Test func theLoaderReadsTheTermsAgainBeforeEachFetch() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let address = { (index: Int) in "https://\(mock.host)/photos/\(index).jpg" }
        let network = StandInTransport([address(1): .body(Self.png), address(2): .body(Self.png)])
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in })
        #expect(await loader.load(Self.request(address(1))) == .loaded(Self.png))
        // The owner tightens the plugin to no automated access while the sheet is up.
        try PluginStore(dataDirectory: data).updateTrust {
            $0.plugins[mock.id]?.tightenings = TermsTightenings(automatedAccess: CatalogTerms.AutomatedAccess.none)
        }
        #expect(await loader.load(Self.request(address(2))) == .failed)
        #expect(network.requests.count == 1)
    }

    @Test func aChangedPluginLoadsNothingAndAsksNothing() async throws {
        let mock = MockCatalogPlugin()
        let (data, scratch) = try await Self.installedMock(mock)
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        try PluginStore(dataDirectory: data).updateTrust {
            $0.plugins[mock.id]?.treeSHA256 = String(repeating: "0", count: 64)
        }
        let photo = "https://\(mock.host)/photos/mc-1.jpg"
        let network = StandInTransport([photo: .body(Self.png)])
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in })
        #expect(await loader.load(Self.request(photo)) == .failed)
        #expect(network.requests.isEmpty)
    }

    @Test func theLoaderFetchesNothingForASourceWithNoManifest() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("thumb-data")
        defer { try? FileManager.default.removeItem(at: data) }
        let photo = "https://img.example.com/made-up/MU-0001.jpg"
        let network = StandInTransport([photo: .body(Self.png)])
        let loader = SuggestionThumbnailLoader(base: network, dataDirectory: data, sleep: { _ in })
        #expect(await loader.load(Self.request(photo, source: "made-up")) == .failed)
        #expect(network.requests.isEmpty)
        #expect(Self.files(in: data).isEmpty)
    }

    // MARK: Guards

    static let sourcesRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Sources")

    /// The words that would put a thumbnail on disk: a file write, a download to a file, a file manager or handle, a
    /// temporary folder, a URL cache or the data directory.
    static let diskWords = [
        "write(" + "to", "." + "download(", "File" + "Manager", "File" + "Handle", "create" + "File",
        "temporary" + "Directory", "NSTemporary" + "Directory", "URL" + "Cache", "Data" + "Directory",
    ]

    /// The thumbnail code fetches into memory and keeps nothing on disk (decisions 1013 and 1020).
    @Test func theThumbnailCodeWritesNothingToDisk() throws {
        for path in [
            "AtelierStudio/Suggestions/SuggestionThumbnails.swift", "AtelierStudioUI/SuggestionThumbnailCache.swift",
            "AtelierStudioUI/SuggestionThumbnail.swift", "AtelierStudioUI/SuggestionThumbnailBinding.swift",
        ] {
            let text = try String(contentsOf: Self.sourcesRoot.appending(path: path), encoding: .utf8)
            #expect(Self.diskWords.filter { text.contains($0) } == [], "\(path)")
        }
        // The sheet's model, the thumbnails' part of it: from the request computation to the screenshot's wait.
        let model = try String(
            contentsOf: Self.sourcesRoot.appending(path: "AtelierStudioUI/StudioModel+Suggestions.swift"),
            encoding: .utf8)
        let thumbnailLines = model.split(separator: "\n").filter { $0.localizedCaseInsensitiveContains("thumbnail") }
        #expect(thumbnailLines.allSatisfy { line in !Self.diskWords.contains { line.contains($0) } })
    }

    /// The live network keeps nothing either: an ephemeral session with no URL cache (decision 1012).
    @Test func theLiveSessionHasNoURLCache() throws {
        let text = try String(
            contentsOf: Self.sourcesRoot.appending(path: "AtelierListing/" + "URLSession" + "Transport.swift"),
            encoding: .utf8)
        #expect(text.contains("URLSessionConfiguration" + ".ephemeral"))
        #expect(text.contains("urlCache" + " = nil"))
        #expect(text.contains("httpCookieStorage" + " = nil"))
    }

    /// Only the scripted launch's stand-in opens a source with no manifest (decision 1021): `scripted: true` is written
    /// once in `Sources/`, in the binding that draws made-up photos.
    @Test func onlyTheDrawnBindingIsScripted() throws {
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(at: Self.sourcesRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            let count = text.components(separatedBy: "scripted: " + "true").count - 1
            if count > 0 { found.append("\(url.lastPathComponent) \(count)") }
        }
        #expect(found == ["SuggestionThumbnailBinding.swift 1"])
    }

    @Test func theStandInRecordsAndAnswers() async {
        let loader = StandInThumbnailLoader { url in url.host == "img.example.com" ? Self.png : nil }
        let shown = Self.request("https://img.example.com/a.jpg", source: "made-up")
        let failing = Self.request("https://other.example.com/b.jpg", source: "made-up")
        #expect(await loader.load(shown) == .loaded(Self.png))
        #expect(await loader.load(failing) == .failed)
        #expect(loader.requests == [shown, failing])
    }
}

extension FeedRecord {
    /// A made-up furniture record with a GTIN shared across sources, for the normalizer's merging.
    static func madeUp(source: String, itemID: String, photo: String) -> FeedRecord {
        FeedRecord(
            source: source, itemID: itemID, identifiers: [.gtin("2000000000015")!], name: "Example Sofa",
            maker: "Example Maker", category: "Furniture > Living Room > Sofas", dimensionFields: FeedDimensions(),
            description: "", price: nil, pageURL: "https://shop.example.com/\(itemID)", photoURLs: [photo],
            evidence: [:])
    }
}
