import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginRemoval")
struct PluginRemovalTests {
    /// Two installed plugins' worth of data: `example-feed` (run once, with products, photos and judgments, a saved
    /// setting and a secret), `example-other` (a source folder and a product), and the made-up source's product.
    struct World {
        var rig: PluginRunnerTests.Rig
        var other: URL

        func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
        func photo(_ id: String) -> URL { rig.store.photos.appending(path: "\(id).jpg") }
    }

    static func world(manifestSecret: Bool = true) async throws -> World {
        let feed = PluginRunnerTests.feedURL
        let rig = try PluginRunnerTests.Rig(
            transport: StandInTransport([feed: PluginRunnerTests.stub(PluginRunnerTests.csv(2))]))
        _ = try await rig.runner().run("example-feed")
        try rig.plugins.updateSettings { $0.values["example-feed"] = ["storeID": "123"] }
        let other = rig.store.sourceFolder("example-other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(SourceRegistryTests.header(source: "example-other").utf8).write(
            to: other.appending(path: "2026-12-01.catalog.jsonl"))
        let ours = SourceExpiryTests.ref("example-feed", "A1", expiresAt: nil)
        let products = [
            SourceExpiryTests.product("own", sources: [ours]),
            SourceExpiryTests.product(
                "shared", sources: [ours, SourceExpiryTests.ref("example-other", "S1", expiresAt: nil)]),
            SourceExpiryTests.product(
                "theirs", sources: [SourceExpiryTests.ref("example-other", "T1", expiresAt: nil)]),
            SourceExpiryTests.product("madeup", sources: [SourceExpiryTests.ref("made-up", "M1", expiresAt: nil)]),
        ]
        try rig.store.write(products: products)
        try FileManager.default.createDirectory(at: rig.store.photos, withIntermediateDirectories: true)
        for product in products {
            try Data("jpg".utf8).write(to: rig.store.photos.appending(path: "\(product.id).jpg"))
        }
        for product in products { try rig.store.appendJudgment(SuggestionStoreTests.judgment(product.id)) }
        return World(rig: rig, other: other)
    }

    @Test func removalWaitsForNoRun() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        let held = try rig.plugins.lockPlugin("example-feed")
        let removal = PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets)
        #expect(throws: PluginRunError.busy("example-feed")) { try removal.remove("example-feed") }
        #expect(world.exists(rig.plugins.folder("example-feed")) && world.exists(rig.folder))
        held.release()
        _ = try removal.remove("example-feed")
        #expect(!world.exists(rig.plugins.root.appending(path: ".run-example-feed.lock")))
    }

    @Test func removalDeletesAPluginsEverything() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        let removal = PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets)
        let summary = try removal.remove("example-feed")
        #expect(summary.productsDropped == 1 && summary.sourceEntriesDropped == 2 && summary.filesDeleted == 1)
        #expect(summary.photosDeleted == 1 && summary.judgmentsDeleted == 1)
        // Gone: its source folder, copy, trust record, settings and secrets.
        #expect(!world.exists(rig.folder))
        #expect(!world.exists(rig.plugins.folder("example-feed")))
        #expect(try rig.plugins.readTrust().plugins["example-feed"] == nil)
        #expect(try rig.plugins.readSettings().values["example-feed"] == nil)
        #expect(rig.secrets.accounts.isEmpty)
        // The run left the plugin's lock file; removal deletes it (decision 1000).
        #expect(!world.exists(rig.plugins.root.appending(path: ".run-example-feed.lock")))
        // Its product and its photo and judgment are gone; the shared one stays, with the other source only.
        let products = try rig.store.products()
        #expect(Set(products.map(\.id)) == ["shared", "theirs", "madeup"])
        #expect(products.first { $0.id == "shared" }?.sources.map(\.source) == ["example-other"])
        #expect(!world.exists(world.photo("own")) && world.exists(world.photo("shared")))
        let judgments = try rig.store.judgments()
        #expect(judgments["own"] == nil && judgments["shared"] != nil && judgments["madeup"] != nil)
        // Another plugin's and the made-up source's are untouched.
        #expect(world.exists(world.other.appending(path: "2026-12-01.catalog.jsonl")))
        #expect(world.exists(world.photo("theirs")) && world.exists(world.photo("madeup")))
        #expect(SourceRegistry.load(store: rig.store).source(id: "example-feed") == nil)
    }

    @Test func removalIsIdempotentAndResumable() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        let removal = PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets)
        rig.secrets.failRemovals(times: 1)
        #expect(throws: PluginRunError.self) { try removal.remove("example-feed") }
        // The data went first; the copy, the trust record and the secret wait for the next call.
        #expect(!world.exists(rig.folder))
        #expect(world.exists(rig.plugins.folder("example-feed")))
        #expect(try rig.plugins.readTrust().plugins["example-feed"] != nil)
        #expect(rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        _ = try removal.remove("example-feed")
        #expect(!world.exists(rig.plugins.folder("example-feed")) && rig.secrets.accounts.isEmpty)
        #expect(try rig.plugins.readTrust().plugins.isEmpty)
        // Nothing is left to remove: the call says so and changes nothing.
        #expect(throws: PluginRunError.notInstalled("example-feed")) { try removal.remove("example-feed") }
        #expect(Set(try rig.store.products().map(\.id)) == ["shared", "theirs", "madeup"])
    }

    @Test func removalKeepsAProductAnotherSourceStillLists() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let removal = PluginRemoval(store: world.rig.store, plugins: world.rig.plugins, secrets: world.rig.secrets)
        _ = try removal.remove("example-feed")
        let shared = try #require(try world.rig.store.products().first { $0.id == "shared" })
        #expect(shared.sources.map(\.source) == ["example-other"])
        #expect(world.exists(world.photo("shared")))
    }

    @Test func removingAnUnknownIdSaysSo() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let removal = PluginRemoval(store: world.rig.store, plugins: world.rig.plugins, secrets: world.rig.secrets)
        #expect(throws: PluginRunError.notInstalled("example-nothing")) { try removal.remove("example-nothing") }
        #expect(throws: PluginRunError.notInstalled("made-up")) { try removal.remove("made-up") }
        #expect(throws: PluginRunError.notInstalled("../x")) { try removal.remove("../x") }
        #expect(world.exists(world.rig.plugins.folder("example-feed")))
    }

    @Test func aTamperedCopyIsStillRemovedWithItsSecrets() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        // Edit a file other than the manifest, so the declared secret is still found.
        let readme = rig.plugins.folder("example-feed").appending(path: "README.md")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: readme.path)
        try Data("changed".utf8).write(to: readme)
        _ = try PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets).remove("example-feed")
        #expect(!world.exists(rig.plugins.folder("example-feed")) && rig.secrets.accounts.isEmpty)
    }

    @Test func anUnreadableManifestStillLosesItsSecretsByTheRecordedKeys() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        #expect(try rig.plugins.readTrust().plugins["example-feed"]?.secretKeys == ["feedToken"])
        let manifest = rig.plugins.folder("example-feed").appending(path: "plugin.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifest.path)
        try Data("not json".utf8).write(to: manifest)
        #expect(rig.plugins.unverifiedManifest("example-feed") == nil)
        _ = try PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets).remove("example-feed")
        #expect(rig.secrets.accounts.isEmpty)
    }

    @Test func aManifestNamingAnotherIdDoesNotRedirectTheSecretsRemoved() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        // The copy's manifest now claims another id; secrets are removed under the id being removed.
        let manifest = rig.plugins.folder("example-feed").appending(path: "plugin.json")
        var changed = try #require(rig.plugins.unverifiedManifest("example-feed"))
        changed.id = "example-other"
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifest.path)
        try ContractCoding.encoder.encode(changed).write(to: manifest)
        try rig.secrets.save("another-secret", plugin: "example-other", key: "feedToken")
        _ = try PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets).remove("example-feed")
        #expect(!rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        #expect(rig.secrets.hasSecret(plugin: "example-other", key: "feedToken"))
    }

    @Test func anUnreadableTrustFileRefusesRemovalAndDeletesNothing() async throws {
        let world = try await Self.world()
        defer { world.rig.clean() }
        let rig = world.rig
        try Data("not json".utf8).write(to: rig.plugins.trustFile)
        let removal = PluginRemoval(store: rig.store, plugins: rig.plugins, secrets: rig.secrets)
        #expect(throws: PluginRunError.self) { try removal.remove("example-feed") }
        #expect(world.exists(rig.folder) && world.exists(rig.plugins.folder("example-feed")))
        #expect(rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        #expect(Set(try rig.store.products().map(\.id)) == ["own", "shared", "theirs", "madeup"])
    }
}
