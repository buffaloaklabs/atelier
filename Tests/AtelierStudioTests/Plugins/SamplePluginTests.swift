import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up feed as a tier-1 plugin, `docs/plugins/samples/example-feed` (decision 917): its manifest is clean, it
/// translates the made-up feed as the built-in reader does, and it installs, runs and indexes end to end over a stand-in
/// network (`StandInTransport`) and in-memory secrets (`InMemoryPluginSecrets`). Nothing here is fetched.
@Suite("SamplePlugin")
struct SamplePluginTests {
    static let sample = repoRoot.appending(path: "docs/plugins/samples/example-feed")
    static let feedAddress = "https://feeds.example.com/made-up-feed.csv"
    static let fetched = Date(timeIntervalSince1970: 1_797_315_300)

    static func manifest() throws -> PluginManifest {
        try PluginManifest.read(Data(contentsOf: sample.appending(path: "plugin.json")))
    }

    @Test func theSampleManifestIsClean() throws {
        let manifest = try Self.manifest()
        #expect(PluginManifestValidator.validate(manifest) == [])
        #expect(manifest.license == "Apache-2.0 OR MIT" && manifest.id == "example-feed" && manifest.tier == 1)
        let issues = JSONSchemaValidator.validate(
            try Data(contentsOf: Self.sample.appending(path: "plugin.json")), against: PluginManifest.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
        let readme = try String(contentsOf: Self.sample.appending(path: "README.md"), encoding: .utf8)
        #expect(readme.contains("SPDX-License-Identifier: Apache-2.0 OR MIT"))
    }

    /// The made-up feed with two rows added: extra photos, and a price that does not read.
    static func feedWithExtras() throws -> Data {
        var text = try String(contentsOf: FeedReaderTests.feedURL, encoding: .utf8)
        if !text.hasSuffix("\n") { text += "\n" }
        text += """
            MU-9001,Example Extra Sofa,An extra row.,https://shop.example.com/products/extra,https://img.example.com/made-up/MU-9001.jpg,"https://img.example.com/made-up/MU-9001-b.jpg, https://img.example.com/made-up/MU-9001-c.jpg",1500.00 USD,Example Maker,,EX9001,Furniture > Living Room > Sofas,,,,84 in,36 in,32 in
            MU-9002,Example Unpriced Sofa,Another row.,https://shop.example.com/products/unpriced,https://img.example.com/made-up/MU-9002.jpg,,call us,Example Maker,,EX9002,Furniture > Living Room > Sofas,,,,,,

            """
        return Data(text.utf8)
    }

    @Test func theSampleTranslatesTheMadeUpFeedLikeItsReader() throws {
        let manifest = try Self.manifest()
        let feed = try Self.feedWithExtras()
        let read = MadeUpFeedReader.read(feed)
        let translated = FeedTranslator.translate(
            feed, feed: try #require(manifest.feed), source: "example-feed", fetchedAt: Self.fetched, maxRecords: 1_000,
            gate: URLGate(hosts: manifest.network.hosts), redactor: SecretRedactor(secrets: []))
        let records = translated.products.map(FeedRecord.init)
        #expect(read.records.count == 47 && records.count == read.records.count)
        #expect(translated.invalidRows == 0)
        var named: Set<String> = []
        for (expected, actual) in zip(read.records, records) {
            var wanted = expected
            wanted.source = "example-feed"
            // The index reads only a US dollar price (decision 868), so a price in another currency is none here.
            if expected.price?.currency != "USD" {
                wanted.price = nil
                named.insert("a price in another currency: \(expected.itemID)")
            }
            #expect(actual == wanted, "\(expected.itemID)")
            if expected.dimensionFields == FeedDimensions(width: nil, depth: nil, height: nil) {
                named.insert("a row with no size: \(expected.itemID)")
            }
            if expected.price == nil { named.insert("an unpriced row: \(expected.itemID)") }
            if expected.photoURLs.count > 1 { named.insert("extra photos: \(expected.itemID)") }
        }
        // The rows the check is about are in the feed.
        #expect(named.contains("a row with no size: MU-0003"))
        #expect(named.contains("a price in another currency: MU-0009"))
        #expect(named.contains("an unpriced row: MU-0008"))
        #expect(named.contains("an unpriced row: MU-9002"))
        #expect(named.contains("extra photos: MU-9001"))
        #expect(records.first { $0.itemID == "MU-9001" }?.photoURLs.count == 3)
    }

    @Test func theSampleInstallsAndRunsEndToEnd() async throws {
        let data = try pluginTestFolder("plugin-data")
        defer { try? FileManager.default.removeItem(at: data) }
        let store = SuggestionStore(dataDirectory: data)
        let plugins = PluginStore(dataDirectory: data)
        defer { try? plugins.remove("example-feed") }
        let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { Self.fetched })
        let plan = try await installer.prepare(.folder(Self.sample))
        #expect(plan.findings.isEmpty)
        _ = try installer.accept(plan)
        let clock = StepClock(Self.fetched)
        let transport = StandInTransport([Self.feedAddress: .file(FeedReaderTests.feedURL)])
        let runner = PluginRunner(
            store: store, plugins: plugins, transport: transport, secrets: InMemoryPluginSecrets(),
            now: { clock.now }, sleep: { _ in })
        let summary = try await runner.run("example-feed")
        #expect(summary.products == 45 && summary.complete && summary.requests == 1)
        #expect(transport.requests.map(\.url.absoluteString) == [Self.feedAddress])

        // The made-up source and the plugin coexist in one registry and one index.
        let feed = try Data(contentsOf: FeedReaderTests.feedURL)
        try CatalogEndToEndTests.install(feed, as: "feed-2026-12-13.csv", source: "made-up", in: store)
        let log = try SuggestionPassLog.create(in: store, source: "made-up", date: Self.fetched)
        _ = try await SuggestionIndexPass(
            store: store, source: MadeUpFeedSource(), records: MadeUpFeedReader.read(feed).records,
            judge: SuggestionIndexPassTests.Recorder().judge(), kindProposer: nil, transport: nil, limit: nil,
            now: { Self.fetched }
        ).run(log: log)
        let registry = SourceRegistry.loadInstalled(store: store)
        #expect(registry.sources.map(\.id) == ["made-up", "example-feed"] && registry.problems.isEmpty)
        let plugin = try #require(registry.source(id: "example-feed"))
        let catalog = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        let header = try #require(catalog.header)
        let pluginLog = try SuggestionPassLog.create(in: store, source: "example-feed", date: Self.fetched)
        _ = try await SuggestionIndexPass(
            store: store, source: plugin, records: catalog.products.map(FeedRecord.init), problems: catalog.problems,
            complete: header.complete,
            stamp: SourceStamp(
                fetchedAt: header.fetchedAt ?? Self.fetched, refreshDays: plugin.terms.refreshDays,
                termsVersion: header.termsVersion),
            judge: SuggestionIndexPassTests.Recorder().judge(), kindProposer: nil, transport: nil, limit: nil,
            now: { Self.fetched }
        ).run(log: pluginLog)
        let products = try store.products()
        let judgments = try store.judgments()
        let harbor = products.filter { $0.name == "Harbor & Pine Low Linen Sofa" }
        #expect(Set(harbor.flatMap { $0.sources.map(\.source) }) == ["example-feed", "made-up"], "\(harbor.count)")
        let sofas = SuggestionMatcher.candidates(
            SuggestionQuery(item: SuggestionMatcherTests.sofa, profile: nil), products: products, judgments: judgments)
        let found = try #require(sofas.candidates.first { $0.product.name == "Harbor & Pine Low Linen Sofa" })
        let width = try #require(found.product.size?.width)
        #expect(abs(width - 86 * 0.0254) < 0.0005)
        let entry = try #require(found.product.sources.first { $0.source == "example-feed" })
        #expect(entry.fetchedAt == Self.fetched && entry.expiresAt == Self.fetched.addingTimeInterval(30 * 86_400))
    }

    @Test func theSampleCasesPassCheck() throws {
        let report = PluginCheck.run(folder: Self.sample)
        #expect(report.isClean, "\(report)")
        let item = try #require(report.cases.first)
        #expect(report.cases.count == 1 && item.name == "basic" && item.compared && item.difference == nil)
        #expect(item.products == 4 && item.unmappedColumns.isEmpty)
    }

    @Test func theSampleCarriesNoRealNames() throws {
        let manifest = try Self.manifest()
        #expect(manifest.network.hosts.allSatisfy { $0.hasSuffix("example.com") })
        let text = try String(contentsOf: Self.sample.appending(path: "plugin.json"), encoding: .utf8)
        let hosts = text.components(separatedBy: "https://").dropFirst().map {
            String($0.prefix { $0 != "/" && $0 != "\"" })
        }
        #expect(!hosts.isEmpty && hosts.allSatisfy { $0.hasSuffix("example.com") }, "\(hosts)")
        let expected = try String(
            contentsOf: Self.sample.appending(path: "tests/basic/expected.jsonl"), encoding: .utf8)
        for line in expected.split(separator: "\n") {
            for host in line.components(separatedBy: "https://").dropFirst().map({
                String($0.prefix { $0 != "/" && $0 != "\"" })
            }) {
                #expect(host.hasSuffix("example.com"), "\(host)")
            }
        }
    }
}
