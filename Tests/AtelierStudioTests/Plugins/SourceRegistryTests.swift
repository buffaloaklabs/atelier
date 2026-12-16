import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("SourceRegistry")
struct SourceRegistryTests {
    static func header(
        source: String, termsVersion: String = "2026-12-01", refreshDays: Int = 7, attribution: String? = nil
    ) -> String {
        let credit = attribution.map { #","attribution":"\#($0)""# } ?? ""
        return
            #"{"type":"header","formatVersion":1,"source":"\#(source)","termsVersion":"\#(termsVersion)","complete":true,"terms":{"mayStoreProducts":true,"mayKeepPhotos":false,"mayKeepModels":false,"mayShowInApp":true,"refreshDays":\#(refreshDays),"automatedAccess":"feed"\#(credit)}}"#
    }

    static func product(_ id: String, source: String) -> String {
        #"{"type":"product","source":"\#(source)","itemID":"\#(id)","name":"Example Sofa \#(id)","pageURL":"https://shop.example.com/p/\#(id)"}"#
    }

    /// A store in a temporary data directory with `files` written under `sources/<folder>/<name>`.
    static func store(_ files: [String: String]) throws -> SuggestionStore {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        for (path, text) in files {
            let url = store.root.appending(path: "sources/\(path)")
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return store
    }

    @Test func loadsTheMadeUpSourceAlone() throws {
        let registry = SourceRegistry.load(store: try Self.store([:]))
        #expect(registry.sources.map(\.id) == ["made-up"])
        #expect(registry.problems.isEmpty)
    }

    @Test func loadsAPluginFromItsNewestCatalogFile() throws {
        let store = try Self.store([
            "example-furniture/2026-12-01.catalog.jsonl": Self.header(source: "example-furniture", refreshDays: 7),
            "example-furniture/2026-12-08.catalog.jsonl":
                Self.header(source: "example-furniture", termsVersion: "2026-12-08", refreshDays: 3) + "\n",
        ])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up", "example-furniture"])
        let source = try #require(registry.source(id: "example-furniture"))
        #expect(source.terms.refreshDays == 3)
        #expect(source.terms.termsVersion == "2026-12-08")
        #expect(source.fileExtensions == ["jsonl"])
        #expect(registry.problems.isEmpty)
    }

    @Test func aHeaderNamingAnotherSourceIsRefused() throws {
        let store = try Self.store(["example-a/2026-12-01.catalog.jsonl": Self.header(source: "example-b")])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up"])
        #expect(registry.source(id: "example-b") == nil)
        #expect(registry.problems.count == 1)
        #expect(registry.problems[0].contains("example-a") && registry.problems[0].contains("example-b"))
    }

    @Test func madeUpIsNeverShadowed() throws {
        var loose = MadeUpFeedSource().terms
        loose.attribution = nil
        let store = try Self.store(["made-up/2026-12-01.catalog.jsonl": Self.header(source: "made-up", refreshDays: 1)])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up"])
        #expect(registry.source(id: "made-up")?.terms == loose)
        #expect(registry.problems.count == 1)
    }

    @Test func aFolderWithNoCatalogFileIsIgnored() throws {
        let store = try Self.store(["example-furniture/feed.csv": "id,title,link\n", "other/notes.txt": "hello"])
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up"])
        #expect(registry.problems.isEmpty)
    }

    @Test func anUnreadableHeaderIsAProblemNotACrash() throws {
        let store = try Self.store([:])
        let url = store.root.appending(path: "sources/example-furniture/2026-12-01.catalog.jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0xFF, 0xFE, 0x00, 0x01, 0x80, 0x90, 0x0A, 0x00]).write(to: url)
        let registry = SourceRegistry.load(store: store)
        #expect(registry.sources.map(\.id) == ["made-up"])
        #expect(registry.problems.count == 1)
    }

    @Test func pluginSourceReadsRecordsAndForcesSource() throws {
        let text = [
            Self.header(source: "example-furniture"), Self.product("EX-1", source: "someone-else"),
            Self.product("EX-2", source: "example-furniture"),
        ].joined(separator: "\n")
        let store = try Self.store(["example-furniture/2026-12-01.catalog.jsonl": text])
        let source = try #require(SourceRegistry.load(store: store).source(id: "example-furniture"))
        let result = source.read(Data(text.utf8))
        #expect(result.records.map(\.itemID) == ["EX-1", "EX-2"])
        #expect(result.records.allSatisfy { $0.source == "example-furniture" })
        #expect(result.problems.count == 1)
    }

    @Test func theStudioShowsAnyRegisteredSourceThatMayBeShownCreditedOrNot() throws {
        let store = try Self.store([
            "example-credit/2026-12-01.catalog.jsonl": Self.header(
                source: "example-credit", attribution: "Example Co."),
            "example-open/2026-12-01.catalog.jsonl": Self.header(source: "example-open"),
        ])
        let registry = SourceRegistry.load(store: store)
        func product(_ id: String, source: String) -> SuggestionProduct {
            var product = SuggestionMatcherTests.product(id)
            product.sources = [ProductSourceRef(source: source, itemID: id)]
            return product
        }
        let shown = SuggestionSources.showable(
            [
                product("a", source: "example-credit"), product("b", source: "example-open"),
                product("c", source: "made-up"), product("d", source: "unregistered"),
            ], registry: registry, now: Date())
        #expect(shown.map(\.id) == ["a", "b", "c"])
    }
}
