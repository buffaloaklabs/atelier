import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// Indexing a plugin's catalog with no model (decision 956).
@Suite("CatalogIndexer")
struct CatalogIndexerTests {
    static let ran = Date(timeIntervalSince1970: 1_797_315_300)

    private func installedAndRun(
        _ mock: MockCatalogPlugin, limit: Int? = nil
    ) async throws -> (SuggestionStore, URL) {
        let data = try MockCatalogPlugin.temporaryFolder("indexer-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let plugins = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { Self.ran })
        _ = try installer.accept(try await installer.prepare(.folder(try mock.write(in: scratch))))
        let store = SuggestionStore(dataDirectory: data)
        let transport: StandInTransport = mock.transport()
        let runner = PluginRunner(
            store: store, plugins: plugins, transport: transport, secrets: InMemoryPluginSecrets(), now: { Self.ran },
            sleep: { _ in })
        _ = try await runner.run(mock.id, limit: limit)
        return (store, data)
    }

    @Test func aCompleteCatalogIsIndexedUnjudgedAndStamped() async throws {
        let mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        let (store, data) = try await installedAndRun(mock)
        defer { try? FileManager.default.removeItem(at: data) }
        let result = try CatalogIndexer.index(
            "example-lamps", store: store, registry: SourceRegistry.loadInstalled(store: store), now: Self.ran)
        #expect(result == CatalogIndexResult(products: 2, skipped: nil))
        let products = try store.products()
        #expect(products.count == 2)
        let sofa = try #require(products.first { $0.name == "Example Mock Sofa" })
        #expect(sofa.kind == .sofa && !sofa.kindProposed)
        let entry = try #require(sofa.sources.first)
        #expect(entry.fetchedAt == Self.ran && entry.expiresAt == Self.ran.addingTimeInterval(30 * 86_400))
        #expect(try store.judgments().isEmpty)
        // The source goes by the name its plugin gives itself.
        let registry = SourceRegistry.loadInstalled(store: store)
        #expect(registry.names == ["example-lamps": "Example Lamps"])
        #expect(SuggestionAttribution.sourceNames(of: products, registry: registry) == ["Example Lamps"])
        // Run again: nothing duplicates.
        _ = try CatalogIndexer.index(
            "example-lamps", store: store, registry: SourceRegistry.loadInstalled(store: store), now: Self.ran)
        #expect(try store.products().count == 2)
    }

    @Test func anUnjudgedProductIsOfferedBySuggest() async throws {
        let mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        let (store, data) = try await installedAndRun(mock)
        defer { try? FileManager.default.removeItem(at: data) }
        _ = try CatalogIndexer.index(
            "example-lamps", store: store, registry: SourceRegistry.loadInstalled(store: store), now: Self.ran)
        let item = PlacedItem(
            id: "sofa-1", kind: .sofa, name: "Sofa", size: ItemSize(width: 2.18, depth: 0.96, height: 0.79),
            position: Vec2(x: 2, z: 4), yawDegrees: 180, placedBy: .user)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: item, profile: nil),
            products: try store.products(), judgments: try store.judgments())
        #expect(list.candidates.map(\.product.name) == ["Example Mock Sofa"])
        #expect(list.candidates.first?.style == .noProfile)
    }

    @Test func anIncompleteCatalogOrAForeignSourceIsNotIndexed() async throws {
        let mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        let (store, data) = try await installedAndRun(mock, limit: 1)
        defer { try? FileManager.default.removeItem(at: data) }
        let registry = SourceRegistry.loadInstalled(store: store)
        let partial = try CatalogIndexer.index("example-lamps", store: store, registry: registry, now: Self.ran)
        #expect(partial.products == 0 && partial.skipped?.contains("incomplete") == true)
        let unknown = try CatalogIndexer.index("example-other", store: store, registry: registry, now: Self.ran)
        #expect(unknown.skipped != nil)
        #expect(try store.products().isEmpty)
    }

    @Test func twoIndexersAtOnceNeverLoseEachOthersProducts() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("indexer-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let store = SuggestionStore(dataDirectory: data)
        var ids: [String] = []
        for n in 1...4 {
            let mock = MockCatalogPlugin(
                id: "example-lamps-\(n)", name: "Example Lamps \(n)",
                products: (1...5).map { .init(id: "L\(n)-\($0)", name: "Example Sofa \(n)-\($0)") })
            let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { Self.ran })
            _ = try installer.accept(try await installer.prepare(.folder(try mock.write(in: scratch))))
            let transport: StandInTransport = mock.transport()
            _ = try await PluginRunner(
                store: store, plugins: plugins, transport: transport, secrets: InMemoryPluginSecrets(),
                now: { Self.ran }, sleep: { _ in }
            ).run(mock.id)
            ids.append(mock.id)
        }
        let registry = SourceRegistry.loadInstalled(store: store)
        await withTaskGroup(of: Void.self) { group in
            for id in ids {
                group.addTask {
                    for _ in 0..<5 {
                        _ = try? CatalogIndexer.index(id, store: store, registry: registry, now: Self.ran)
                    }
                }
            }
        }
        #expect(try store.products().count == 20)
    }
}
