import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

@Suite("PluginRunner")
struct PluginRunnerTests {
    static let secret = "tok_9f8e7d6c"
    static let feedURL = "https://feeds.example.com/products.csv?token=\(secret)"

    /// A plugin installed in a temporary data directory, a stand-in network and a clock that moves by hand.
    struct Rig {
        var data: URL
        var scratch: URL
        var store: SuggestionStore
        var plugins: PluginStore
        var transport: StandInTransport
        var secrets: InMemoryPluginSecrets
        var clock: StepClock

        init(
            transport: StandInTransport = StandInTransport(), hasSecret: Bool = true,
            manifest: PluginManifest? = nil
        ) throws {
            data = try pluginTestFolder("plugin-data")
            scratch = try pluginTestFolder("plugin-source")
            store = SuggestionStore(dataDirectory: data)
            plugins = PluginStore(dataDirectory: data)
            self.transport = transport
            secrets = InMemoryPluginSecrets()
            clock = StepClock()
            if hasSecret { try secrets.save(PluginRunnerTests.secret, plugin: "example-feed", key: "feedToken") }
            let made =
                manifest
                ?? PluginManifestValidatorTests.manifest {
                    $0.id = "example-feed"
                    $0.network.maxRecords = 100
                }
            try PluginStoreTests.install(plugins, from: try writeMadeUpPlugin(in: scratch, manifest: made))
        }

        func runner() -> PluginRunner {
            let clock = clock
            return PluginRunner(
                store: store, plugins: plugins, transport: transport, secrets: secrets, now: { clock.now },
                sleep: { _ in })
        }

        var folder: URL { store.sourceFolder("example-feed") }

        func files() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }

        /// Every file's name and bytes, to compare before and after.
        func snapshot() -> [String: Data] {
            Dictionary(
                uniqueKeysWithValues: files().map {
                    ($0, (try? Data(contentsOf: folder.appending(path: $0))) ?? Data())
                })
        }

        func clean() {
            try? plugins.remove("example-feed")
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            for url in [data, scratch] { try? FileManager.default.removeItem(at: url) }
        }
    }

    static func csv(_ rows: Int, photo: (Int) -> String = { "https://img.example.com/\($0).jpg" }) -> String {
        "id,title,link,image_link,extra_image_link,price\n"
            + (1...max(rows, 1)).prefix(rows).map { i in
                "A\(i),Example Sofa \(i),https://shop.example.com/p/\(i),\(photo(i)),,\(1000 + i).00 USD"
            }.joined(separator: "\n") + "\n"
    }

    static func stub(_ text: String, status: Int = 200) -> StandInTransport.Stub {
        .body(Data(text.utf8), status: status)
    }

    @Test func aRunWritesAFullSnapshotWithItsHeader() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 4 && summary.added == 4 && summary.removed == 0 && summary.complete)
        #expect(summary.requests == 1 && summary.bytes > 0)
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        let header = try #require(read.header)
        #expect(header.source == "example-feed" && header.termsVersion == "2026-12-01" && header.complete)
        #expect(header.fetchedAt == rig.clock.now)
        #expect(header.terms == PluginManifestValidatorTests.manifest().terms.catalogTerms)
        #expect(read.products.map(\.itemID) == ["A1", "A2", "A3", "A4"] && read.problems.isEmpty)
        #expect(rig.transport.requests[0].url.absoluteString.contains(Self.secret))
        let registry = SourceRegistry.load(store: rig.store)
        let source = try #require(registry.source(id: "example-feed"))
        #expect(source.read(try Data(contentsOf: summary.file)).records.count == 4)
        #expect(summary.file.lastPathComponent == "20261215-061500.catalog.jsonl")
    }

    @Test func aSecondCompleteRunDropsWhatTheFeedNoLongerLists() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        rig.clock.advance(60)
        rig.transport.stub(Self.feedURL, Self.stub(Self.csv(3)))
        let summary = try await rig.runner().run("example-feed")
        #expect(summary.products == 3 && summary.removed == 1 && summary.added == 0 && summary.complete)
        #expect(rig.files().count == 2)
    }

    @Test func aLimitedRunKeepsTheRest() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        rig.clock.advance(60)
        let summary = try await rig.runner().run("example-feed", limit: 2)
        #expect(!summary.complete && summary.products == 4 && summary.removed == 0)
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        #expect(read.header?.complete == false && read.products.count == 4)
    }

    /// A product the run never reached keeps the time it was really fetched, so its old price expires (decision 1866).
    @Test func aRunThatStopsEarlyLeavesTheRestAtTheirOwnFetchTimes() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        let first = try await rig.runner().run("example-feed")
        let firstTime = try #require(try Self.header(of: first).fetchedAt)
        rig.clock.advance(86_400)
        let second = try Self.header(of: await rig.runner().run("example-feed", limit: 2))
        #expect(second.fetchedAt == firstTime)
        let secondTime = firstTime.addingTimeInterval(86_400)
        #expect(second.itemFetchTimes == ["A1": secondTime, "A2": secondTime])
        rig.clock.advance(86_400)
        let third = try Self.header(of: await rig.runner().run("example-feed", limit: 1))
        #expect(third.fetchedAt == firstTime)
        #expect(third.itemFetchTimes == ["A1": secondTime.addingTimeInterval(86_400), "A2": secondTime])
        rig.clock.advance(86_400)
        let whole = try Self.header(of: await rig.runner().run("example-feed"))
        #expect(whole.complete && whole.laterFetches == nil)
        #expect(whole.fetchedAt == firstTime.addingTimeInterval(3 * 86_400))
    }

    private static func header(of summary: PluginRunSummary) throws -> CatalogHeader {
        try #require(CatalogReader.read(Data(contentsOf: summary.file), expectedSource: "example-feed").header)
    }

    @Test func aFeedCutByAStrayQuoteIsIncompleteAndDropsNothing() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        rig.clock.advance(60)
        var lines = Self.csv(4).split(separator: "\n").map(String.init)
        lines[3] = lines[3].replacingOccurrences(of: "Example Sofa 3", with: "\"Example Sofa 3")
        rig.transport.stub(Self.feedURL, Self.stub(lines.joined(separator: "\n") + "\n"))
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 4 && summary.removed == 0)
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed")
        #expect(read.header?.complete == false && read.products.map(\.itemID) == ["A1", "A2", "A3", "A4"])
    }

    @Test func aFirstLimitedRunWritesOnlyWhatItRead() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed", limit: 2)
        #expect(!summary.complete && summary.products == 2)
    }

    @Test func maxRecordsEndsThePassIncomplete() async throws {
        let manifest = PluginManifestValidatorTests.manifest {
            $0.id = "example-feed"
            $0.network.maxRecords = 3
        }
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]), manifest: manifest)
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 3)
    }

    @Test func aMostlyBrokenFeedIsIncomplete() async throws {
        let text = """
            id,title,link,image_link,extra_image_link,price
            A1,Example Sofa 1,https://shop.example.com/p/1,,,10.00 USD
            A2,,https://shop.example.com/p/2,,,10.00 USD
            A3,,https://shop.example.com/p/3,,,10.00 USD
            A4,,https://shop.example.com/p/4,,,10.00 USD
            """
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(text)]))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        #expect(!summary.complete && summary.products == 1)
        #expect(summary.problems.contains { $0.hasPrefix("Line 3:") })
    }

    @Test func anEmptyOrGarbledFeedWritesNothing() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        let before = rig.snapshot()
        rig.clock.advance(60)
        let bad = [
            "<!DOCTYPE html><html><body>Service unavailable</body></html>",
            "id,title,link,image_link,extra_image_link,price\n",
            "ident,title,link\nA1,Example,https://shop.example.com/p/1\n",
            "",
        ]
        for body in bad {
            rig.transport.stub(Self.feedURL, Self.stub(body))
            await #expect(throws: PluginRunError.self, "\(body.prefix(20))") {
                try await rig.runner().run("example-feed")
            }
            #expect(rig.snapshot() == before, "\(body.prefix(20))")
        }
    }

    @Test func aFailedFetchWritesNothing() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(4))]))
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        let before = rig.snapshot()
        rig.clock.advance(60)
        let failures: [StandInTransport.Stub] = [
            Self.stub("oops", status: 500), .failure(.timedOut), .failure(.tooLarge(limit: 1)),
            .declaring(length: 2_000_000_000),
            .body(Data(), status: 302, headers: ["location": "https://evil.example.net/x"]),
        ]
        for failure in failures {
            rig.transport.stub(Self.feedURL, failure)
            do {
                _ = try await rig.runner().run("example-feed")
                Issue.record("a failed fetch wrote a file")
            } catch {
                guard case .fetchFailed = error else {
                    Issue.record("\(error)")
                    continue
                }
            }
            #expect(rig.snapshot() == before)
        }
    }

    @Test func termsCanForbidARun() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        for tightening in [
            TermsTightenings(storeProducts: false),
            TermsTightenings(automatedAccess: CatalogTerms.AutomatedAccess.none),
        ] {
            try rig.plugins.updateTrust { $0.plugins["example-feed"]?.tightenings = tightening }
            do {
                _ = try await rig.runner().run("example-feed")
                Issue.record("ran")
            } catch {
                guard case .termsForbid = error else {
                    Issue.record("\(error)")
                    continue
                }
            }
        }
        #expect(rig.transport.requests.isEmpty && rig.files().isEmpty)
    }

    @Test func aTighteningShortensTheHeadersRefresh() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        try rig.plugins.updateTrust {
            $0.plugins["example-feed"]?.tightenings = TermsTightenings(keepPhotos: false, refreshDays: 3)
        }
        let summary = try await rig.runner().run("example-feed")
        let header = try #require(
            CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-feed").header)
        #expect(header.terms.refreshDays == 3 && header.terms.mayKeepPhotos == false)
        #expect(header.termsVersion == "2026-12-01")
    }

    @Test func aTamperedCopyIsRefusedBeforeAnyRequest() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        let manifest = rig.plugins.folder("example-feed").appending(path: "plugin.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifest.path)
        try Data("{}".utf8).write(to: manifest)
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("ran")
        } catch {
            #expect(error == .changedSinceTrusted("example-feed"))
        }
        #expect(rig.transport.requests.isEmpty)
        do {
            _ = try await rig.runner().run("example-other")
        } catch {
            #expect(error == .notInstalled("example-other"))
        }
    }

    @Test func aMissingRequiredSettingIsNamed() async throws {
        let rig = try Rig(hasSecret: false)
        defer { rig.clean() }
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("ran")
        } catch {
            #expect(error == .settingMissing("feedToken"))
        }
        #expect(rig.transport.requests.isEmpty)
    }

    @Test func aPresentSettingIsSubstitutedIntoTheUrlAndAHeader() async throws {
        let manifest = PluginManifestValidatorTests.manifest {
            $0.id = "example-feed"
            $0.feed?.headers = ["Authorization": "Bearer {feedToken}"]
        }
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]), manifest: manifest)
        defer { rig.clean() }
        _ = try await rig.runner().run("example-feed")
        let request = try #require(rig.transport.requests.first)
        #expect(request.url.absoluteString == Self.feedURL)
        #expect(request.headers["Authorization"] == "Bearer \(Self.secret)")
    }

    @Test func aSecretNeverAppearsInAnyOutput() async throws {
        let echoing = Self.csv(4) { "https://img.example.com/\($0).jpg?token=\(Self.secret)" }
            .replacingOccurrences(
                of: "https://shop.example.com/p/2,", with: "https://shop.example.com/p/2?t=tok%5F9f8e7d6c,")
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(echoing)]))
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-feed")
        let written = try Data(contentsOf: summary.file)
        let text = String(decoding: written, as: UTF8.self)
        for form in [Self.secret, "tok%5F9f8e7d6c", "tok%5f9f8e7d6c"] {
            #expect(!text.contains(form), "file: \(form)")
            #expect(!summary.problems.joined().contains(form), "problems: \(form)")
        }
        #expect(summary.products == 3)
        // A stand-in error that names the secret surfaces redacted.
        rig.transport.stub(
            Self.feedURL, .failure(.unreachable("GET \(Self.feedURL) failed; token \(Self.secret); tok%5F9f8e7d6c")))
        rig.clock.advance(60)
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("ran")
        } catch {
            for form in [Self.secret, "tok%5F9f8e7d6c"] {
                #expect(!error.description.contains(form), "\(error)")
            }
        }
        // And a redirect that echoes it.
        rig.transport.stub(
            Self.feedURL,
            .body(Data(), status: 302, headers: ["location": "https://evil.example.net/x?token=\(Self.secret)"]))
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("ran")
        } catch {
            #expect(!error.description.contains(Self.secret), "\(error)")
        }
        for name in rig.files() {
            #expect(!(try String(contentsOf: rig.folder.appending(path: name), encoding: .utf8)).contains(Self.secret))
        }
    }

    @Test func oldFilesArePruned() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        for _ in 0..<4 {
            _ = try await rig.runner().run("example-feed")
            rig.clock.advance(60)
        }
        #expect(rig.files().count == PluginRunner.filesKept)
    }

    @Test func theFileIsWrittenAtomically() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        try FileManager.default.createDirectory(at: rig.folder, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: rig.folder.path)
        do {
            _ = try await rig.runner().run("example-feed")
            Issue.record("wrote into a read-only folder")
        } catch {
            guard case .storeFailed = error else {
                Issue.record("\(error)")
                return
            }
        }
        #expect(rig.files().isEmpty)
    }

    @Test func aRunNeverTouchesAnotherSourcesFolder() async throws {
        let rig = try Rig(transport: StandInTransport([Self.feedURL: Self.stub(Self.csv(2))]))
        defer { rig.clean() }
        let other = rig.store.sourceFolder("example-other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: other.appending(path: "20260101-000000.catalog.jsonl"))
        _ = try await rig.runner().run("example-feed")
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path) == ["20260101-000000.catalog.jsonl"])
    }
}

/// A run re-verifies the plugin right before it writes, so a plugin removed while its feed was fetched leaves no catalog
/// behind (decision 958).
@Suite("PluginRunner removal race")
struct PluginRunnerRemovalRaceTests {
    @Test func aPluginRemovedDuringTheFetchWritesNothing() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("race-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        let plugins = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { Date() })
        _ = try installer.accept(try await installer.prepare(.folder(try mock.write(in: scratch))))
        let store = SuggestionStore(dataDirectory: data)
        let base: StandInTransport = mock.transport()
        let removing = RemovingTransport(base: base) { try? plugins.remove("example-lamps") }
        let runner = PluginRunner(
            store: store, plugins: plugins, transport: removing, secrets: InMemoryPluginSecrets(), now: { Date() },
            sleep: { _ in })
        await #expect(throws: PluginRunError.notInstalled("example-lamps")) { try await runner.run("example-lamps") }
        #expect(!FileManager.default.fileExists(atPath: store.sourceFolder("example-lamps").path))
    }
}

/// A transport that removes the plugin as its feed is served.
private struct RemovingTransport: HTTPTransport {
    var base: StandInTransport
    var onData: @Sendable () -> Void

    func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        let response = try await base.data(for: request)
        onData()
        return response
    }

    func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError) {
        try await base.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
    }
}
