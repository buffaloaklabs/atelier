import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// `PluginUpdater` over made-up plugins in temporary folders, a stand-in git, in-memory secrets and a stand-in program
/// host: no network, Keychain or process.
@Suite("PluginUpdater")
struct PluginUpdaterTests {
    static let now = Date(timeIntervalSince1970: 1_797_315_300)

    /// A data folder, a folder the plugin is written in, and the stand-ins.
    struct Rig {
        var data: URL
        var scratch: URL
        var plugins: PluginStore
        var suggestions: SuggestionStore
        var secrets = InMemoryPluginSecrets()
        var fetcher: StandInSourceFetcher
        var host: StandInProgramHost

        init(fetcher: StandInSourceFetcher = StandInSourceFetcher(), host: StandInProgramHost = StandInProgramHost())
            throws
        {
            data = try pluginTestFolder("update-data")
            scratch = try pluginTestFolder("update-source")
            plugins = PluginStore(dataDirectory: data)
            suggestions = SuggestionStore(dataDirectory: data)
            self.fetcher = fetcher
            self.host = host
        }

        var updater: PluginUpdater {
            PluginUpdater(
                store: plugins, fetcher: fetcher, now: { PluginUpdaterTests.now }, secrets: secrets,
                suggestionStore: suggestions, programs: host)
        }

        /// Writes `manifest` as the plugin folder `scratch/<id>`, replacing what was there, and returns the folder.
        @discardableResult
        func write(_ manifest: PluginManifest, extra: [String: String] = [:]) throws -> URL {
            try? FileManager.default.removeItem(at: scratch.appending(path: manifest.id))
            return try writeMadeUpPlugin(in: scratch, named: manifest.id, manifest: manifest, extra: extra)
        }

        func install(_ manifest: PluginManifest, extra: [String: String] = [:]) async throws {
            let installer = PluginInstaller(
                store: plugins, fetcher: fetcher, now: { PluginUpdaterTests.now }, programs: host)
            _ = try installer.accept(try await installer.prepare(.folder(try write(manifest, extra: extra))))
        }

        func clean() {
            for id in plugins.installedIDs() { try? plugins.remove(id) }
            for url in [data, scratch] { try? FileManager.default.removeItem(at: url) }
        }
    }

    static func manifest(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        PluginManifestValidatorTests.manifest {
            $0.id = "example-feed"
            $0.settings = [
                PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                PluginSetting(key: "storeID", label: "Store"),
                PluginSetting(key: "region", label: "Region"),
                PluginSetting(key: "oldKey", label: "Old key", secret: true),
            ]
            edit(&$0)
        }
    }

    @Test func anUnchangedUpdateWritesNothing() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        let trust = try Data(contentsOf: rig.plugins.trustFile)
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.isUnchanged && plan.reasons.isEmpty)
        #expect(PluginUpdateSummary.lines(plan).contains { $0.contains("the one you accepted") })
        _ = try rig.updater.accept(plan)
        #expect(try Data(contentsOf: rig.plugins.trustFile) == trust)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: rig.plugins.root.path).filter {
                $0.hasPrefix(".staging-") || $0.hasPrefix(".incoming-")
            }.isEmpty)
    }

    @Test func settingsSecretsAndTighteningsAreKeptAndDroppedOnesDeleted() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        try rig.secrets.save("old_5a4b3c2d", plugin: "example-feed", key: "oldKey")
        try rig.plugins.updateSettings { $0.values["example-feed"] = ["storeID": "42", "region": "west"] }
        try rig.plugins.updateTrust { $0.plugins["example-feed"]?.tightenings = TermsTightenings(keepModels: false) }
        try rig.write(
            Self.manifest {
                $0.version = "1.1.0"
                $0.settings = [
                    PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                    PluginSetting(key: "storeID", label: "Store"),
                    PluginSetting(key: "catalog", label: "Catalog", required: true),
                ]
            })
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.changes.settingsRemoved == ["oldKey", "region"])
        #expect(plan.changes.settingsAdded.map(\.key) == ["catalog"])
        let lines = PluginUpdateSummary.lines(plan).joined(separator: "\n")
        #expect(lines.contains("1.0.0 -> 1.1.0") && lines.contains("setting removed: region"))
        let outcome = try rig.updater.accept(plan)
        #expect(outcome.installed.manifest.version == "1.1.0" && outcome.problems.isEmpty)
        #expect(Set(outcome.settingsDropped) == ["oldKey", "region"] && outcome.secretsDeleted == ["oldKey"])
        #expect(try rig.plugins.readSettings().values["example-feed"] == ["storeID": "42"])
        #expect(rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        #expect(!rig.secrets.hasSecret(plugin: "example-feed", key: "oldKey"))
        let record = try #require(try rig.plugins.readTrust().plugins["example-feed"])
        #expect(record.tightenings == TermsTightenings(keepModels: false))
        #expect(record.secretKeys == ["feedToken"])
        #expect(record.treeSHA256 == plan.treeHash)
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.1.0")
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: rig.plugins.root.path).filter {
                $0.hasPrefix(".")
            }.allSatisfy { $0 == ".lock" || $0.hasPrefix(".run-") })
    }

    @Test func aSettingWhoseSecretFlagFlippedLosesItsValue() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.secrets.save("old_5a4b3c2d", plugin: "example-feed", key: "oldKey")
        try rig.plugins.updateSettings { $0.values["example-feed"] = ["storeID": "42"] }
        try rig.write(
            Self.manifest {
                $0.settings[1].secret = true
                $0.settings[3].secret = false
            })
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.changes.settingsTurnedSecret == ["storeID"] && plan.changes.settingsTurnedPlain == ["oldKey"])
        let outcome = try rig.updater.accept(plan)
        #expect(try rig.plugins.readSettings().values["example-feed"] == nil)
        #expect(!rig.secrets.hasSecret(plugin: "example-feed", key: "oldKey"))
        #expect(outcome.secretsDeleted == ["oldKey"])
    }

    @Test func anotherIdIsRefused() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        let other = try writeMadeUpPlugin(in: rig.scratch, named: "other", manifest: Self.manifest { $0.id = "other" })
        await #expect(throws: PluginInstallError.differentID(installed: "example-feed", found: "other")) {
            try await rig.updater.prepare(id: "example-feed", from: .folder(other))
        }
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: rig.plugins.root.path).filter {
                $0.hasPrefix(".staging-")
            }.isEmpty)
    }

    @Test func aPluginNotInstalledIsRefused() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        await #expect(throws: PluginInstallError.notInstalled("example-feed")) {
            try await rig.updater.prepare(id: "example-feed")
        }
    }

    @Test func aTermsVersionAloneAsksForItAndNotForTerms() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.terms.termsVersion = "2026-12-15" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.reasons == [.termsVersion, .files])
        #expect(plan.changes.changedFields == ["/terms/termsVersion"])
        rig.updater.discard(plan)
    }

    @Test func hostsTermsAndFieldsAreShown() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(
            Self.manifest {
                $0.network.hosts = ["feeds.example.com", "cdn.example.com"]
                $0.terms.refreshDays = 3
                $0.feed?.url = "https://feeds.example.com/v2.csv?token={feedToken}"
            })
        let plan = try await rig.updater.prepare(id: "example-feed")
        defer { rig.updater.discard(plan) }
        #expect(plan.changes.hostsAdded == ["cdn.example.com"] && plan.changes.hostsRemoved == ["img.example.com"])
        #expect(plan.reasons == [.hosts, .terms, .files])
        #expect(plan.changes.changedFields == ["/feed/url", "/network/hosts", "/terms/refreshDays"])
        let lines = PluginUpdateSummary.lines(plan).joined(separator: "\n")
        for text in [
            "hosts added: cdn.example.com", "hosts removed: img.example.com", "refreshed within 7 days",
            "terms now: products kept, photos deleted once judged, shown in the app, refreshed within 3 days",
            "Asking because the hosts it may reach changed, the terms changed, its files changed.",
            PluginInstallSummary.enforcementNote,
        ] {
            #expect(lines.contains(text), "\(text) in \(lines)")
        }
    }

    @Test func anErrorFindingBlocksTheUpdate() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.network.hosts = ["127.0.0.1"] })
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.hasErrors)
        #expect(throws: PluginInstallError.self) { try rig.updater.accept(plan) }
        rig.updater.discard(plan)
        #expect(try rig.plugins.verify("example-feed").manifest.network.hosts.contains("img.example.com"))
    }

    @Test func aChangedCopyIsReplacedByTheUpdate() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        let readme = rig.plugins.folder("example-feed").appending(path: "README.md")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: rig.plugins.folder("example-feed").path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: readme.path)
        try Data("Changed.\n".utf8).write(to: readme)
        #expect(throws: PluginInstallError.changedSinceTrusted("example-feed")) {
            try rig.plugins.verify("example-feed")
        }
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(!plan.isUnchanged && plan.reasons == [.changedCopy])
        _ = try rig.updater.accept(plan)
        #expect(try rig.plugins.verify("example-feed").intact)
    }

    @Test func aGitPluginIsCheckedOutAgainAndItsNewCommitRecorded() async throws {
        let sources = try pluginTestFolder("update-git")
        defer { try? FileManager.default.removeItem(at: sources) }
        let first = try writeMadeUpPlugin(in: sources, named: "first", manifest: Self.manifest())
        let second = try writeMadeUpPlugin(
            in: sources, named: "second", manifest: Self.manifest { $0.version = "2.0.0" })
        let address = "https://git.example.com/example/feed.git"
        let rig = try Rig(fetcher: StandInSourceFetcher([address: (first, "aaaa1111")]))
        defer { rig.clean() }
        let installer = PluginInstaller(store: rig.plugins, fetcher: rig.fetcher, now: { Self.now })
        _ = try installer.accept(try await installer.prepare(.git(try #require(URL(string: address)))))
        var updated = rig
        updated.fetcher = StandInSourceFetcher([address: (second, "bbbb2222")])
        let plan = try await updated.updater.prepare(id: "example-feed")
        #expect(plan.origin == .git(url: address, commit: "bbbb2222"))
        _ = try updated.updater.accept(plan)
        #expect(try rig.plugins.readTrust().plugins["example-feed"]?.origin == .git(url: address, commit: "bbbb2222"))
        #expect(updated.fetcher.requests == [.https(try #require(URL(string: address)))])
    }

    @Test func aProgramUpdateProbesTheSandboxAndClearsQuarantineAfterYes() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let script = ["bin/plugin": "#!/bin/sh\nexit 0\n"]
        try await rig.install(ProgramFixture.manifest(), extra: script)
        try rig.write(ProgramFixture.manifest { $0.version = "0.4.0" }, extra: script)
        let refusing = PluginUpdater(
            store: rig.plugins, fetcher: rig.fetcher, now: { Self.now }, secrets: rig.secrets,
            suggestionStore: rig.suggestions, programs: StandInProgramHost(probe: .unavailable("made up")))
        await #expect(throws: PluginInstallError.sandboxUnavailable("made up")) {
            try await refusing.prepare(id: "example-program")
        }
        let cleared = rig.host.quarantineCleared.count
        let plan = try await rig.updater.prepare(id: "example-program")
        #expect(rig.host.quarantineCleared.count == cleared)
        let lines = PluginUpdateSummary.lines(plan).joined(separator: "\n")
        #expect(lines.contains("0.3.0 -> 0.4.0") && !lines.contains("program was"))
        _ = try rig.updater.accept(plan)
        #expect(rig.host.quarantineCleared.count == cleared + 1)
        #expect(try rig.plugins.verify("example-program").manifest.version == "0.4.0")
        #expect(try rig.plugins.readTrust().plugins["example-program"]?.program?.interpreter == "/bin/sh")
    }

    // MARK: Stored data

    /// Installs the mock plugin with `edit` applied to its manifest, runs it once and indexes its products, and gives
    /// each product a photo.
    static func installRunAndIndex(
        _ rig: Rig, edit: (inout PluginManifest) -> Void
    ) async throws -> MockCatalogPlugin {
        let mock = MockCatalogPlugin(id: "example-mock")
        let folder = try mock.write(in: rig.scratch)
        var manifest = mock.manifest
        edit(&manifest)
        try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
        let installer = PluginInstaller(store: rig.plugins, fetcher: rig.fetcher, now: { now })
        _ = try installer.accept(try await installer.prepare(.folder(folder)))
        let runner = PluginRunner(
            store: rig.suggestions, plugins: rig.plugins, transport: mock.transport() as StandInTransport,
            secrets: rig.secrets,
            now: { now }, sleep: { _ in })
        _ = try await runner.run(mock.id)
        _ = try CatalogIndexer.index(
            mock.id, store: rig.suggestions, registry: SourceRegistry.loadInstalled(store: rig.suggestions), now: now)
        try FileManager.default.createDirectory(at: rig.suggestions.photos, withIntermediateDirectories: true)
        for product in try rig.suggestions.products() {
            try Data([1, 2, 3]).write(to: rig.suggestions.photos.appending(path: "\(product.id).jpg"))
        }
        return mock
    }

    static func update(_ rig: Rig, _ mock: MockCatalogPlugin, edit: (inout PluginManifest) -> Void) async throws
        -> PluginUpdateOutcome
    {
        var manifest = mock.manifest
        edit(&manifest)
        let folder = rig.scratch.appending(path: mock.id)
        try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
        return try rig.updater.accept(try await rig.updater.prepare(id: mock.id))
    }

    static func photoCount(_ rig: Rig) -> Int {
        ((try? FileManager.default.contentsOfDirectory(atPath: rig.suggestions.photos.path)) ?? []).count
    }

    @Test func theFetchedDataIsKeptWhenTheTermsAreNoStricter() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await Self.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        let products = try rig.suggestions.products()
        let file = try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(mock.id)))
        let bytes = try Data(contentsOf: file)
        let outcome = try await Self.update(rig, mock) {
            $0.terms.mayKeepPhotos = true
            $0.version = "1.0.1"
        }
        #expect(outcome.stored == StoredTermsEffect())
        #expect(try rig.suggestions.products() == products && (try Data(contentsOf: file)) == bytes)
        #expect(Self.photoCount(rig) == products.count)
    }

    @Test func storingTurnedOffRemovesTheSourcesData() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await Self.installRunAndIndex(rig) { _ in }
        #expect(try !rig.suggestions.products().isEmpty)
        let outcome = try await Self.update(rig, mock) { $0.terms.mayStoreProducts = false }
        #expect(outcome.stored.headersRewritten == 1 && (outcome.stored.removed?.productsDropped ?? 0) > 0)
        #expect(try rig.suggestions.products().isEmpty && Self.photoCount(rig) == 0)
        #expect(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(mock.id)) == nil)
    }

    @Test func photosTurnedOffDeletesThePhotosAndHidingTakesEffectAtOnce() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await Self.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        let count = try rig.suggestions.products().count
        #expect(Self.photoCount(rig) == count)
        let outcome = try await Self.update(rig, mock) {
            $0.terms.mayShowInApp = false
            $0.terms.attribution = "Products from Example Mock"
        }
        #expect(outcome.stored.photosDeleted == count && Self.photoCount(rig) == 0)
        #expect(try rig.suggestions.products().count == count)
        let terms = try #require(SourceRegistry.loadInstalled(store: rig.suggestions).source(id: mock.id)?.terms)
        #expect(!terms.mayShowInApp && !terms.mayKeepPhotos && terms.attribution == "Products from Example Mock")
        #expect(terms.termsVersion == "2026-12-01")
    }

    /// A listing's age deletes nothing, whatever the removal deadline (decision 1868).
    @Test func aShorterRemovalDeadlineDeletesNothingStored() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await Self.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        let count = try rig.suggestions.products().count
        let updater = PluginUpdater(
            store: rig.plugins, fetcher: rig.fetcher, now: { Self.now.addingTimeInterval(33 * 86_400) },
            secrets: rig.secrets, suggestionStore: rig.suggestions, programs: rig.host)
        var manifest = mock.manifest
        manifest.terms.mayKeepPhotos = true
        manifest.terms.removalDeadlineDays = 1
        try ContractCoding.encoder.encode(manifest).write(
            to: rig.scratch.appending(path: mock.id).appending(path: "plugin.json"))
        let plan = try await updater.prepare(id: mock.id)
        #expect(plan.dataLoss.words == nil)
        _ = try updater.accept(plan)
        #expect(try count > 0 && rig.suggestions.products().count == count)
    }
}
