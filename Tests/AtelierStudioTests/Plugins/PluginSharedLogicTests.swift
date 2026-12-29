import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// What the CLI and the Catalogs pane share (decision 950): the overview of an installed plugin, the install summary,
/// the tightening rules and the check on a typed setting.
@Suite("Plugin shared logic")
struct PluginSharedLogicTests {
    static let fetched = Date(timeIntervalSince1970: 1_797_315_300)
    static let day: TimeInterval = 86_400

    private func mock() -> MockCatalogPlugin {
        var mock = MockCatalogPlugin(id: "example-lamps", name: "Example Lamps")
        mock.attribution = "Products from Example Lamps"
        mock.settings = [
            PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
            PluginSetting(key: "storeID", label: "Store", secret: false, required: false),
        ]
        return mock
    }

    @Test func theOverviewReadsAnInstalledPluginBeforeAndAfterARun() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("overview-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugin = mock()
        let folder = try plugin.write(in: scratch)
        let store = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(store: store, fetcher: StandInSourceFetcher(), now: { Self.fetched })
        _ = try installer.accept(try await installer.prepare(.folder(folder)))
        let suggestions = SuggestionStore(dataDirectory: data)
        let secrets = InMemoryPluginSecrets()

        var rows = try PluginSummary.read(store: store, suggestions: suggestions, secrets: secrets, now: Self.fetched)
        let before = try #require(rows.first)
        #expect(rows.count == 1 && before.id == "example-lamps" && before.lastRun == nil && before.intact)
        #expect(before.missingSettings == ["feedToken"])
        #expect(
            before.settings.map(\.isSet) == [false, false] && before.terms.attribution == "Products from Example Lamps")

        try secrets.save("a-made-up-token", plugin: "example-lamps", key: "feedToken")
        try store.updateSettings { $0.values["example-lamps", default: [:]]["storeID"] = "123" }
        let runner = PluginRunner(
            store: suggestions, plugins: store, transport: plugin.transport() as StandInTransport, secrets: secrets,
            now: { Self.fetched }, sleep: { _ in })
        _ = try await runner.run("example-lamps")

        rows = try PluginSummary.read(store: store, suggestions: suggestions, secrets: secrets, now: Self.fetched)
        let after = try #require(rows.first)
        #expect(after.lastRun == PluginSummary.LastRun(fetchedAt: Self.fetched, products: 2, complete: true))
        #expect(after.missingSettings.isEmpty && after.expiredProducts == 0)
        #expect(after.settings.first { $0.key == "storeID" }?.plainValue == "123")
        #expect(after.settings.first { $0.key == "feedToken" }?.plainValue == nil)

        // The pass is indexed so its entries carry stamps; 31 days on they are expired.
        let file = try #require(SourceRegistry.newestCatalogFile(in: suggestions.sourceFolder("example-lamps")))
        let bytes = try Data(contentsOf: file)
        let header = try #require(CatalogReader.read(bytes, expectedSource: "example-lamps").header)
        let source = PluginSource(id: "example-lamps", header: header, tightenings: nil)
        let products = SuggestionNormalizer.normalize(
            source.read(bytes).records, source: "example-lamps", into: [], seenAt: Self.fetched,
            stamp: SourceStamp(fetchedAt: Self.fetched, refreshDays: 30, termsVersion: "2026-12-01"))
        try suggestions.write(products: products)
        let later = try PluginSummary.read(
            store: store, suggestions: suggestions, secrets: secrets,
            now: Self.fetched.addingTimeInterval(31 * Self.day))
        #expect(later.first?.expiredProducts == 2)
        let text = PluginSummaryText.lastRun(after.lastRun) { _ in "T" }
        #expect(text == "fetched T, 2 products, complete")
        #expect(PluginSummaryText.lastRun(nil) { _ in "T" } == "not run yet")
    }

    @Test func aChangedCopyIsMarkedNotDropped() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("overview-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let folder = try mock().write(in: scratch)
        let store = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(store: store, fetcher: StandInSourceFetcher(), now: { Self.fetched })
        _ = try installer.accept(try await installer.prepare(.folder(folder)))
        let copy = store.folder("example-lamps").appending(path: "tests/basic/feed.csv")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path)
        try Data("tampered".utf8).write(to: copy)
        let rows = try PluginSummary.read(
            store: store, suggestions: SuggestionStore(dataDirectory: data), secrets: nil, now: Self.fetched)
        #expect(rows.count == 1 && rows.first?.intact == false)
    }

    @Test func theInstallSummaryNamesWhatTheOwnerAccepts() async throws {
        let data = try MockCatalogPlugin.temporaryFolder("summary-data")
        let scratch = try MockCatalogPlugin.temporaryFolder()
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let folder = try mock().write(in: scratch)
        let installer = PluginInstaller(
            store: PluginStore(dataDirectory: data), fetcher: StandInSourceFetcher(), now: { Self.fetched })
        let plan = try await installer.prepare(.folder(folder))
        defer { installer.discard(plan) }
        let lines = PluginInstallSummary.lines(plan)
        #expect(lines.first == "Example Lamps 1.0.0 (id example-lamps, tier 1)")
        #expect(lines.contains("  license: Apache-2.0 OR MIT"))
        #expect(lines.contains("  hosts it may reach: feeds.example.com"))
        #expect(lines.contains("  attribution: Products from Example Lamps"))
        #expect(lines.contains("  secrets, kept in this Mac's keychain: feedToken"))
        #expect(lines.contains { $0.hasPrefix("  files hash: ") && $0.count > 20 })
        #expect(lines.last == PluginInstallSummary.enforcementNote)
    }

    @Test func tighteningOnlyEverMakesTermsStricter() throws {
        let terms = mock().manifest.terms
        var tightened = try TermsTightening.apply(
            TermsTightening.Request(noPhotos: true, refreshDays: 10, access: CatalogTerms.AutomatedAccess.none),
            to: TermsTightenings(),
            manifest: terms)
        #expect(
            tightened.keepPhotos == false && tightened.refreshDays == 10
                && tightened.automatedAccess == CatalogTerms.AutomatedAccess.none)
        // A looser later request leaves the stricter one.
        tightened = try TermsTightening.apply(
            TermsTightening.Request(refreshDays: 20, access: .feed), to: tightened, manifest: terms)
        #expect(tightened.refreshDays == 10 && tightened.automatedAccess == CatalogTerms.AutomatedAccess.none)
        #expect(throws: TighteningError.loosens(option: "--refresh-days", requested: "99", manifest: "30")) {
            try TermsTightening.apply(TermsTightening.Request(refreshDays: 99), to: tightened, manifest: terms)
        }
        #expect(throws: TighteningError.belowOne("--removal-days")) {
            try TermsTightening.apply(TermsTightening.Request(removalDays: 0), to: tightened, manifest: terms)
        }
        #expect(throws: TighteningError.loosens(option: "--access", requested: "allowed", manifest: "feed")) {
            try TermsTightening.apply(TermsTightening.Request(access: .allowed), to: tightened, manifest: terms)
        }
        let cleared = try TermsTightening.apply(TermsTightening.Request(clear: true), to: tightened, manifest: terms)
        #expect(cleared.isEmpty)
    }

    @Test func aPlainSettingMayNotHoldALineBreak() throws {
        #expect(try PluginSettingEntry.checkedPlain("store 12", key: "storeID") == "store 12")
        // Return in a field nobody typed in keeps what is saved (decision 1977).
        #expect(PluginSettingEntry.plainToSave(typed: nil, saved: "store 12") == nil)
        #expect(PluginSettingEntry.plainToSave(typed: "store 12", saved: "store 12") == nil)
        #expect(PluginSettingEntry.plainToSave(typed: "", saved: nil) == nil)
        #expect(PluginSettingEntry.plainToSave(typed: "store 13", saved: "store 12") == "store 13")
        #expect(PluginSettingEntry.plainToSave(typed: "", saved: "store 12") == "")
        #expect(throws: PluginSettingsError.invalidValue("storeID")) {
            try PluginSettingEntry.checkedPlain("a\nb", key: "storeID")
        }
        #expect(throws: PluginSettingsError.missing("storeID")) {
            try PluginSettingEntry.checkedPlain("", key: "storeID")
        }
    }
}
