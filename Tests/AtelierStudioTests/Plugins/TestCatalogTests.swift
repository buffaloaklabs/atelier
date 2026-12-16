import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `Tools/TestCatalog`, the made-up catalog the owner hosts (decisions 932 and 933): its plugin is clean and passes its
/// offline cases, its feed translates, and every address in it is on the one made-up host. Nothing here is fetched.
@Suite("TestCatalog")
struct TestCatalogTests {
    static let root = repoRoot.appending(path: "Tools/TestCatalog")
    static let plugin = root.appending(path: "plugin")
    static let host = "drawingroom-test-catalog.buffaloak.workers.dev"

    static func manifest() throws -> PluginManifest {
        try PluginManifest.read(Data(contentsOf: plugin.appending(path: "plugin.json")))
    }

    @Test func theManifestIsCleanAndReachesOnlyItsOwnHost() throws {
        let manifest = try Self.manifest()
        #expect(PluginManifestValidator.validate(manifest) == [])
        #expect(manifest.id == "drawingroom-test-catalog" && manifest.license == "Apache-2.0 OR MIT")
        #expect(manifest.network.hosts == [Self.host])
        #expect(try #require(manifest.feed).url == "https://\(Self.host)/feed.csv")
        let readme = try String(contentsOf: Self.root.appending(path: "README.md"), encoding: .utf8)
        #expect(readme.contains("SPDX-License-Identifier: Apache-2.0 OR MIT"))
    }

    @Test func theCasesPassCheck() {
        let report = PluginCheck.run(folder: Self.plugin)
        #expect(report.isClean, "\(report)")
        #expect(
            report.cases.map(\.name) == ["basic"] && report.cases.allSatisfy { $0.compared && $0.difference == nil })
    }

    @Test func theWholeFeedTranslatesAndEveryAddressIsOnTheHost() throws {
        let manifest = try Self.manifest()
        let feed = try Data(contentsOf: Self.root.appending(path: "public/feed.csv"))
        let translated = FeedTranslator.translate(
            feed, feed: try #require(manifest.feed), source: manifest.id, fetchedAt: Date(timeIntervalSince1970: 0),
            maxRecords: manifest.network.maxRecords ?? 1_000, gate: URLGate(hosts: manifest.network.hosts),
            redactor: SecretRedactor(secrets: []))
        #expect(translated.products.count == 44 && translated.invalidRows == 0 && translated.reachedEnd)
        for product in translated.products {
            let addresses = [product.pageURL] + product.photos.map(\.url)
            for address in addresses { #expect(URL(string: address)?.host == Self.host, "\(address)") }
        }
        // The awkward rows the README names are in the feed.
        let byID = Dictionary(uniqueKeysWithValues: translated.products.map { ($0.itemID, $0) })
        #expect(byID["TC-0038"]?.dimensions == nil && byID["TC-0044"]?.offers.isEmpty == true)
        #expect(byID["TC-0040"]?.offers.first?.currency == "EUR")
        #expect(byID["TC-0041"]?.description?.contains("\"all in oak\"") == true)
    }

    @Test func thePhotosAreSmallPNGsAndTheSiteSaysWhatItIs() throws {
        let photos = Self.root.appending(path: "public/photos")
        let files = try FileManager.default.contentsOfDirectory(atPath: photos.path).sorted()
        #expect(files.count == 6)
        for file in files {
            let data = try Data(contentsOf: photos.appending(path: file))
            #expect(data.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]) && data.count < 5_000, "\(file)")
        }
        let page = try String(contentsOf: Self.root.appending(path: "public/index.html"), encoding: .utf8)
        #expect(page.contains("made-up test catalog") && page.contains("not a store"))
    }
}
