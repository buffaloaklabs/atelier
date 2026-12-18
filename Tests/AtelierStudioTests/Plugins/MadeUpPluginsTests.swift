import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up plugins in `Fixtures/plugins/` (decisions 940 to 945): each manifest and test case checks offline, and
/// each runs end to end over a stand-in network serving its `recorded/` responses. Nothing is fetched.
@Suite("MadeUpPlugins")
struct MadeUpPluginsTests {
    static let root = repoRoot.appending(path: "Fixtures/plugins")
    static let good = [
        "example-json-api", "example-xml-feed", "example-pages", "example-graphql-feed", "example-expired",
        "example-shopify-json",
    ]

    static func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    static func recorded(_ id: String, _ name: String) -> StandInTransport.Stub {
        .file(folder(id).appending(path: "recorded/\(name)"))
    }

    /// A data directory with the fixture installed as an owner who accepted it, and a runner over `transport`.
    struct Rig {
        var data: URL
        var plugins: PluginStore
        var store: SuggestionStore
        var secrets = InMemoryPluginSecrets()
        var transport: StandInTransport
        var id: String

        init(
            _ id: String, transport: StandInTransport, settings: [String: String] = [:], secret: [String: String] = [:]
        )
            throws
        {
            self.id = id
            self.transport = transport
            data = try pluginTestFolder("made-up-plugin")
            plugins = PluginStore(dataDirectory: data)
            store = SuggestionStore(dataDirectory: data)
            _ = try PluginStoreTests.install(plugins, from: MadeUpPluginsTests.folder(id))
            try plugins.updateSettings { $0.values[id] = settings }
            for (key, value) in secret { try secrets.save(value, plugin: id, key: key) }
        }

        func run(limit: Int? = nil) async throws -> PluginRunSummary {
            try await PluginRunner(
                store: store, plugins: plugins, transport: transport, secrets: secrets,
                now: { Date(timeIntervalSince1970: 1_797_315_300) }, sleep: { _ in }
            ).run(id, limit: limit)
        }

        func products(_ summary: PluginRunSummary) throws -> [CatalogProduct] {
            CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: id).products
        }

        func clean() {
            try? plugins.remove(id)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: store.sourceFolder(id).path)
            try? FileManager.default.removeItem(at: data)
        }
    }

    // MARK: Offline

    @Test(arguments: good) func eachGoodPluginChecksCleanOffline(_ id: String) {
        let report = PluginCheck.run(folder: Self.folder(id))
        #expect(report.manifestError == nil && report.findings.isEmpty, "\(report.findings)")
        #expect(!report.cases.isEmpty && report.cases.allSatisfy { $0.compared && $0.difference == nil })
        #expect(report.isClean)
    }

    /// Two merchants of the network repeat an `id`; the joined item ID keeps both, and a record with no `adId` is
    /// skipped (decision 1009).
    @Test func theGraphQLFeedKeepsTwoMerchantsSharingAnID() throws {
        let report = PluginCheck.run(folder: Self.folder("example-graphql-feed"))
        let item = try #require(report.cases.first { $0.name == "two-merchants" })
        #expect(item.rows == 3 && item.products == 2 && item.invalidRows == 1, "\(item.problems)")
        #expect(!item.problems.contains { $0.contains("listed twice") } && item.compared && item.difference == nil)
    }

    @Test func theBadManifestIsRefusedForEachReason() {
        let report = PluginCheck.run(folder: Self.folder("example-bad-manifest"))
        #expect(report.manifestError == nil && !report.isClean)
        let paths = Set(report.findings.filter { $0.severity == .error }.map(\.path))
        let expected: Set<String> = [
            "/id", "/network/hosts/0", "/network/hosts/1", "/network/requestsPerSecond", "/feed/url", "/feed/rowPath",
            "/feed/pagination/maxPages", "/feed/pagination/param", "/network/maxRecords", "/feed/delimiter",
            "/feed/fields/bogus", "/feed/fields/name",
        ]
        #expect(paths == expected, "\(paths.symmetricDifference(expected))")
    }

    @Test func everyFixtureNamesOnlyExampleHostsAndIsLicensed() throws {
        for id in Self.good + ["example-bad-manifest"] {
            let manifest = try PluginManifest.read(Data(contentsOf: Self.folder(id).appending(path: "plugin.json")))
            #expect(manifest.license == "Apache-2.0 OR MIT")
            #expect(manifest.network.hosts.allSatisfy { $0.hasSuffix("example.com") || id == "example-bad-manifest" })
            let readme = try String(contentsOf: Self.folder(id).appending(path: "README.md"), encoding: .utf8)
            #expect(readme.contains("SPDX-License-Identifier: Apache-2.0 OR MIT"))
        }
    }

    // MARK: Run

    @Test func theJSONAPIIsReadPageByPage() async throws {
        let transport = StandInTransport([
            "https://api.example.com/v1/products?page=1": Self.recorded("example-json-api", "page-1.json"),
            "https://api.example.com/v1/products?page=2": Self.recorded("example-json-api", "page-2.json"),
        ])
        let rig = try Rig("example-json-api", transport: transport, secret: ["apiKey": "key_123456"])
        defer { rig.clean() }
        let summary = try await rig.run()
        #expect(summary.complete && summary.products == 5 && summary.requests == 2)
        #expect(transport.requests[0].headers["Authorization"] == "Bearer key_123456")
        let products = try rig.products(summary)
        #expect(products.map(\.itemID) == ["JA-1", "JA-2", "JA-3", "JA-4", "JA-5"])
        #expect(products[0].dimensions?.width == "84 in" && products[0].offers.first?.amount == "1899.00")
        #expect(SourceRegistry.load(store: rig.store).source(id: "example-json-api") != nil)
    }

    /// A store shaped like Shopify's `/products.json`: page numbers until an empty page, and page links built from
    /// each product's handle by a template (decision 1100).
    @Test func theShopifyShapedFeedIsReadUntilAnEmptyPageWithPageLinksFromHandles() async throws {
        let base = "https://shop.example.com/products.json?limit=250&page="
        let transport = StandInTransport([
            base + "1": Self.recorded("example-shopify-json", "page-1.json"),
            base + "2": Self.recorded("example-shopify-json", "page-2.json"),
            base + "3": Self.recorded("example-shopify-json", "page-3.json"),
        ])
        let rig = try Rig("example-shopify-json", transport: transport)
        defer { rig.clean() }
        let summary = try await rig.run()
        #expect(summary.complete && summary.products == 5 && summary.requests == 3, "\(summary)")
        let products = try rig.products(summary)
        #expect(products.map(\.itemID) == ["7001", "7002", "7003", "7004", "7005"])
        #expect(products[0].pageURL == "https://shop.example.com/products/example-oak-sofa")
        #expect(products[0].photos.count == 2 && products[0].offers.first?.amount == "1899.00")
        #expect(products[0].offers.first?.currency == "USD" && products[0].maker == "Example Maker")
    }

    /// A handle that is a list, or none, leaves the product without a page link: skipped, never guessed.
    @Test func theShopifyShapedCaseSkipsAProductWithSeveralHandles() {
        let report = PluginCheck.run(folder: Self.folder("example-shopify-json"))
        let item = report.cases.first { $0.name == "several-handles" }
        #expect(item?.rows == 3 && item?.products == 1 && item?.invalidRows == 2, "\(item?.problems ?? [])")
        #expect(item?.problems.contains { $0.contains("placeholder handle holds 2 values") } == true)
    }

    @Test func theXMLFeedIsRead() async throws {
        let transport = StandInTransport([
            "https://feeds.example.com/catalog.xml": Self.recorded("example-xml-feed", "feed.xml")
        ])
        let rig = try Rig("example-xml-feed", transport: transport)
        defer { rig.clean() }
        let summary = try await rig.run()
        #expect(summary.complete && summary.products == 3)
        #expect(try rig.products(summary)[0].offers.first?.currency == "USD")
    }

    @Test func thePagesPluginCrawlsItsSitemapWithinItsLimits() async throws {
        func page(_ name: String) -> StandInTransport.Stub { Self.recorded("example-pages", "pages/\(name).html") }
        let transport = StandInTransport([
            "https://shop.example.com/sitemap.xml": Self.recorded("example-pages", "sitemap.xml"),
            "https://shop.example.com/robots.txt": Self.recorded("example-pages", "robots.txt"),
            "https://shop.example.com/p/sofa": page("sofa"), "https://shop.example.com/p/chair": page("chair"),
            "https://shop.example.com/p/category": page("category"),
        ])
        let rig = try Rig("example-pages", transport: transport)
        defer { rig.clean() }
        let summary = try await rig.run()
        #expect(summary.complete && summary.products == 2 && summary.requests == 5)
        #expect(try rig.products(summary).map(\.itemID) == ["PG-1", "PG-2"])
    }

    static func graphQLTransport(secondPage: StandInTransport.Stub? = nil) -> StandInTransport {
        StandInTransport(sequences: [
            "https://ads.example.com/query": [
                recorded("example-graphql-feed", "page-1.json"),
                secondPage ?? recorded("example-graphql-feed", "page-2.json"),
            ]
        ])
    }

    static let graphQLSettings = ["companyId": "1234567", "pid": "7654321"]

    @Test func theGraphQLFeedIsPostedPagedAndItsDeletesAreWritten() async throws {
        let transport = Self.graphQLTransport()
        let rig = try Rig(
            "example-graphql-feed", transport: transport, settings: Self.graphQLSettings,
            secret: ["token": "tok_abcdef"])
        defer { rig.clean() }
        let summary = try await rig.run()
        #expect(summary.complete && summary.requests == 2)
        // Three products stay, each named by its merchant and its own ID (decision 1009); the fourth is flagged
        // `isDeleted` and is left out of a complete snapshot.
        #expect(try rig.products(summary).map(\.itemID) == ["9001:GQ-1", "9001:GQ-2", "9002:GQ-3"])
        let requests = transport.requests
        #expect(requests.allSatisfy { $0.method == "POST" && $0.headers["Authorization"] == "Bearer tok_abcdef" })
        func body(_ request: HTTPRequest) throws -> [String: Any] {
            let data = try #require(request.body)
            return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        }
        let first = try body(requests[0])
        let variables = try #require(first["variables"] as? [String: Any])
        #expect(variables["companyId"] as? String == "1234567" && variables["offset"] as? Int == 0)
        #expect((first["query"] as? String)?.contains("linkCode(pid: \"7654321\")") == true)
        #expect((try body(requests[1])["variables"] as? [String: Any])?["offset"] as? Int == 2)
        #expect(!String(decoding: requests[0].body ?? Data(), as: UTF8.self).contains("tok_abcdef"))
    }

    @Test func aDeleteThenReachesTheMergedSnapshotOfAnIncompleteRun() async throws {
        let rig = try Rig(
            "example-graphql-feed", transport: Self.graphQLTransport(), settings: Self.graphQLSettings,
            secret: ["token": "tok_abcdef"])
        defer { rig.clean() }
        _ = try await rig.run()
        // The next pass is cut short after one page: it drops nothing it did not see.
        rig.transport.stub(
            "https://ads.example.com/query", MadeUpPluginsTests.recorded("example-graphql-feed", "page-1.json"))
        let second = try await PluginRunner(
            store: rig.store, plugins: rig.plugins, transport: rig.transport, secrets: rig.secrets,
            now: { Date(timeIntervalSince1970: 1_797_315_400) }, sleep: { _ in }
        ).run("example-graphql-feed", limit: 2)
        #expect(!second.complete && second.products == 3)
    }

    @Test func aGraphQLErrorFailsTheRunAndTheTokenIsNotInTheMessage() async throws {
        let transport = StandInTransport([
            "https://ads.example.com/query": Self.recorded("example-graphql-feed", "errors.json")
        ])
        let rig = try Rig(
            "example-graphql-feed", transport: transport, settings: Self.graphQLSettings,
            secret: ["token": "tok_abcdef"])
        defer { rig.clean() }
        do {
            _ = try await rig.run()
            Issue.record("a GraphQL error was read as a page")
        } catch {
            let text = "\(error)"
            #expect(text.contains("Not authorized") && !text.contains("tok_abcdef"))
        }
    }

    @Test func aMissingSettingStopsTheGraphQLRunBeforeAnyRequest() async throws {
        let transport = Self.graphQLTransport()
        let rig = try Rig(
            "example-graphql-feed", transport: transport, settings: ["companyId": "1"], secret: ["token": "tok_abcdef"])
        defer { rig.clean() }
        await #expect(throws: PluginRunError.self) { _ = try await rig.run() }
        #expect(transport.requests.isEmpty)
    }

    // MARK: Expired records

    @Test func theExpiredCatalogsProductsAreHiddenOnceTheirRefreshHasPassed() throws {
        let data = try pluginTestFolder("expired")
        defer { try? FileManager.default.removeItem(at: data) }
        let store = SuggestionStore(dataDirectory: data)
        let folder = store.sourceFolder("example-expired")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = Self.folder("example-expired").appending(path: "catalog/2026-11-01.catalog.jsonl")
        try FileManager.default.copyItem(at: file, to: folder.appending(path: file.lastPathComponent))
        let registry = SourceRegistry.load(store: store)
        let source = try #require(registry.source(id: "example-expired"))
        let read = CatalogReader.read(try Data(contentsOf: file), expectedSource: "example-expired")
        let fetched = try #require(read.header?.fetchedAt)
        let days = try #require(source.terms.refreshDays)
        let expires = fetched.addingTimeInterval(Double(days) * 86_400)
        let refs = read.products.map {
            ProductSourceRef(
                source: "example-expired", itemID: $0.itemID, fetchedAt: fetched, expiresAt: expires,
                termsVersion: source.terms.termsVersion)
        }
        #expect(refs.count == 3 && days == 7)
        let early = fetched.addingTimeInterval(86_400)
        let today = Date(timeIntervalSince1970: 1_797_315_300)
        #expect(refs.allSatisfy { !$0.isExpired(at: early) } && refs.allSatisfy { $0.isExpired(at: today) })
    }
}
