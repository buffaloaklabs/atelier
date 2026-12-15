import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginRegistryTrust")
struct PluginRegistryTrustTests {
    static func trust(_ tightenings: TermsTightenings) -> PluginTrustFile {
        PluginTrustFile(plugins: [
            "example-furniture": PluginTrustRecord(
                manifestSHA256: "a", treeSHA256: "b", acceptedTermsVersion: "2026-12-01", acceptedHosts: [],
                acceptedAt: Date(timeIntervalSince1970: 1_797_315_300), origin: .folder("/made/up"),
                tightenings: tightenings)
        ])
    }

    static func store() throws -> SuggestionStore {
        try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture")
        ])
    }

    @Test func aTighteningAppliesToAnAlreadyWrittenFile() throws {
        let store = try Self.store()
        let before = try #require(SourceRegistry.load(store: store).source(id: "example-furniture"))
        #expect(before.terms.mayShowInApp)
        let registry = SourceRegistry.load(store: store, trust: Self.trust(TermsTightenings(showInApp: false)))
        let source = try #require(registry.source(id: "example-furniture"))
        #expect(!source.terms.mayShowInApp && !source.terms.showableInStudio)
        // The studio hides what it may not show, with no new run.
        let product = SourceExpiryTests.product(
            "a", sources: [SourceExpiryTests.ref("example-furniture", "1", expiresAt: nil)])
        #expect(SuggestionSources.showable([product], registry: registry, now: SourceExpiryTests.day1).isEmpty)
    }

    @Test func aTighteningCannotLoosenAHeader() throws {
        let store = try SourceRegistryTests.store([
            "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture")
        ])
        let stated = try #require(SourceRegistry.load(store: store).source(id: "example-furniture")).terms
        let loosened = TermsTightenings(
            storeProducts: true, keepPhotos: true, keepModels: true, showInApp: true, refreshDays: 9999,
            automatedAccess: .allowed)
        let registry = SourceRegistry.load(store: store, trust: Self.trust(loosened))
        #expect(try #require(registry.source(id: "example-furniture")).terms == stated)
        let tight = SourceRegistry.load(store: store, trust: Self.trust(TermsTightenings(keepPhotos: false)))
        #expect(try #require(tight.source(id: "example-furniture")).terms.mayKeepPhotos == false)
    }

    @Test func aTighteningShortensTheRefreshWindow() throws {
        let store = try Self.store()
        let stated = try #require(SourceRegistry.load(store: store).source(id: "example-furniture")).terms
        let days = try #require(stated.refreshDays)
        let registry = SourceRegistry.load(store: store, trust: Self.trust(TermsTightenings(refreshDays: days - 1)))
        #expect(try #require(registry.source(id: "example-furniture")).terms.refreshDays == days - 1)
    }

    @Test func aSourceWithNoTrustRecordKeepsPhaseOneBehavior() throws {
        let store = try Self.store()
        let other = PluginTrustFile(plugins: [:])
        let plain = try #require(SourceRegistry.load(store: store).source(id: "example-furniture")).terms
        let registry = SourceRegistry.load(store: store, trust: other)
        #expect(try #require(registry.source(id: "example-furniture")).terms == plain)
        #expect(registry.sources.map(\.id) == SourceRegistry.load(store: store).sources.map(\.id))
    }

    @Test func installedTighteningsAreReadFromThePluginStore() throws {
        let store = try Self.store()
        let data = store.root.deletingLastPathComponent()
        try PluginStore(dataDirectory: data).updateTrust {
            $0 = Self.trust(TermsTightenings(showInApp: false))
        }
        let source = try #require(SourceRegistry.loadInstalled(store: store).source(id: "example-furniture"))
        #expect(!source.terms.mayShowInApp)
        // A trust file from a newer build is a named problem, and the plugin's source is not loaded: failing closed.
        // The plugin has a copy under `plugins/`.
        let copy = PluginStore(dataDirectory: data).folder("example-furniture")
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try Data("{\"schemaVersion\": 9, \"plugins\": {}}".utf8).write(to: PluginStore(dataDirectory: data).trustFile)
        let registry = SourceRegistry.loadInstalled(store: store)
        #expect(registry.problems.contains { $0.contains("trust.json") })
        #expect(registry.problems.contains { $0.contains("example-furniture") })
        #expect(registry.source(id: "example-furniture") == nil)
        #expect(registry.source(id: "made-up") != nil)
    }

    @Test func aHandPlacedSourceStillLoadsWhenTheTrustFileCannotBeRead() throws {
        let store = try Self.store()
        let data = store.root.deletingLastPathComponent()
        let plugins = PluginStore(dataDirectory: data)
        try FileManager.default.createDirectory(at: plugins.root, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: plugins.trustFile)
        let registry = SourceRegistry.loadInstalled(store: store)
        #expect(registry.source(id: "example-furniture") != nil)
        #expect(registry.problems.contains { $0.contains("trust.json") })
    }

    @Test func aCopyWithNoTrustRecordIsRefused() throws {
        let store = try Self.store()
        let data = store.root.deletingLastPathComponent()
        let plugins = PluginStore(dataDirectory: data)
        try FileManager.default.createDirectory(
            at: plugins.folder("example-furniture"), withIntermediateDirectories: true)
        // The trust file is readable and names another plugin only.
        try plugins.updateTrust {
            $0 = PluginTrustFile(plugins: ["other": Self.trust(TermsTightenings()).plugins.values.first!])
        }
        let registry = SourceRegistry.loadInstalled(store: store)
        #expect(registry.source(id: "example-furniture") == nil)
        #expect(registry.problems.contains { $0.contains("no trust record") })
    }
}
