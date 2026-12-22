import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up plugins `--catalogs-demo` installs (decision 954): installed as an owner who accepted them, one run
/// just now and one 40 days ago, both indexed, over a stand-in network.
@Suite("CatalogsDemo")
struct CatalogsDemoTests {
    /// Runs `body` on a thread outside the shared pool. The demo blocks its thread until a task of its own ends, as it
    /// may on the main thread at launch; on a pooled thread it could hold the last one, which that task needs, and the
    /// whole test run would stop.
    private static func onItsOwnThread(_ body: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            Thread { continuation.resume(with: Result { try body() }) }.start()
        }
    }

    @Test func twoPluginsAreInstalledRunAndIndexed() async throws {
        let data = FileManager.default.temporaryDirectory.appending(
            path: "catalogs-demo-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: data) }
        let suggestions = SuggestionStore(dataDirectory: data)
        let now = Date(timeIntervalSince1970: 1_797_315_300)
        try await Self.onItsOwnThread {
            try CatalogsDemo.install(into: data, suggestions: suggestions, now: now)
        }
        let rows = try PluginSummary.read(
            store: PluginStore(dataDirectory: data), suggestions: suggestions, secrets: InMemoryPluginSecrets(),
            now: now)
        #expect(rows.map(\.id) == ["example-furniture", "example-home"])
        let furniture = try #require(rows.first)
        #expect(furniture.terms.attribution == "Products from Example Furniture" && furniture.intact)
        #expect(furniture.missingSettings == ["feedToken"] && furniture.expiredProducts == 0)
        #expect(furniture.lastRun?.products == 4 && furniture.lastRun?.complete == true)
        let home = try #require(rows.last)
        #expect(home.expiredProducts == 2 && home.terms.attribution == nil)
        #expect(!FileManager.default.fileExists(atPath: data.appending(path: ".demo-plugins").path))
        let products = try suggestions.products()
        #expect(products.count == 6 && products.allSatisfy { $0.sources.count == 1 })
        // Everything it wrote is made up: example.com pages.
        #expect(products.allSatisfy { $0.pageURL.contains("example.com") })
    }

    /// `--catalogs-update` (decision 1033): a made-up version 1.1.0 where the demo plugin was installed from, whose
    /// shorter removal deadline deletes the listings that expired five days ago, and which adds a host.
    @Test func aPublishedUpdateIsReadFromWhereThePluginWasInstalled() async throws {
        let data = FileManager.default.temporaryDirectory.appending(
            path: "catalogs-demo-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: data) }
        let suggestions = SuggestionStore(dataDirectory: data)
        let now = Date(timeIntervalSince1970: 1_797_315_300)
        try await Self.onItsOwnThread {
            try CatalogsDemo.install(into: data, suggestions: suggestions, now: now)
            try CatalogsDemo.publishUpdate(of: "example-home", in: data)
        }
        let updater = PluginUpdater(
            store: PluginStore(dataDirectory: data), fetcher: StandInSourceFetcher(), now: { now },
            secrets: InMemoryPluginSecrets(), suggestionStore: suggestions)
        let plan = try await updater.prepare(id: "example-home")
        defer { updater.discard(plan) }
        #expect(plan.manifest.version == "1.1.0" && !plan.hasErrors)
        #expect(plan.changes.hostsAdded == ["images.example.com"])
        #expect(plan.dataLoss.expiredListings == 2 && plan.reasons.contains(.deletesData))
        #expect(plan.manifest.network.hosts.allSatisfy { $0.hasSuffix("example.com") })
    }
}
