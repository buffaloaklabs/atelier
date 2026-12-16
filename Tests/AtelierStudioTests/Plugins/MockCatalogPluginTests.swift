import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// `MockCatalogPlugin` (decision 935): the made-up plugin the plugin tests build from a few parameters. Its manifest
/// is clean, its folder passes `plugins check`, and a test installs and runs it over its stand-in network in a few lines.
@Suite("MockCatalogPlugin")
struct MockCatalogPluginTests {
    static let awkward = MockCatalogPlugin(
        products: [
            .init(id: "MC-1", name: "Example Mock Sofa"),
            .init(id: "MC-2", name: "Example Mock, \"Quoted\" Chair", width: nil, depth: nil, height: nil, price: nil),
        ])

    @Test func theManifestIsCleanAndItsFolderPassesCheck() throws {
        let mock = Self.awkward
        #expect(PluginManifestValidator.validate(mock.manifest) == [])
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let report = PluginCheck.run(folder: try mock.write(in: scratch))
        #expect(report.isClean, "\(report)")
        #expect(
            mock.manifest.network.hosts == ["feeds.example.com"]
                && mock.feedAddress.hasSuffix("example.com/products.csv"))
    }

    @Test func installingAndRunningWritesItsCatalog() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("mock-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let mock = Self.awkward
        let transport = mock.transport()
        let summary = try await mock.installAndRun(dataDirectory: data, scratch: scratch, transport: transport)
        #expect(summary.products == 2 && summary.complete && summary.requests == 1)
        #expect(transport.requests.map(\.url.absoluteString) == [mock.feedAddress])
        let catalog = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: mock.id)
        let byID = Dictionary(uniqueKeysWithValues: catalog.products.map { ($0.itemID, $0) })
        #expect(byID["MC-1"]?.dimensions?.width == "86 in" && byID["MC-1"]?.offers.first?.amount == "1899.00")
        #expect(byID["MC-2"]?.name == "Example Mock, \"Quoted\" Chair")
        #expect(byID["MC-2"]?.dimensions == nil && byID["MC-2"]?.offers.isEmpty == true)
        let registry = SourceRegistry.loadInstalled(store: SuggestionStore(dataDirectory: data))
        #expect(registry.source(id: mock.id) != nil && registry.problems.isEmpty)
    }
}
