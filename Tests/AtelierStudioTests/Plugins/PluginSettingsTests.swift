import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginSettings")
struct PluginSettingsTests {
    static let manifest = PluginManifestValidatorTests.manifest {
        $0.id = "example-feed"
        $0.settings = [
            PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
            PluginSetting(key: "storeID", label: "Store", secret: false, required: false),
        ]
    }

    @Test func aRequiredSettingMissingNamesItAndNotItsValue() {
        let secrets = InMemoryPluginSecrets()
        do {
            _ = try ResolvedSettings.resolve(manifest: Self.manifest, plain: [:], secrets: secrets)
            Issue.record("resolved")
        } catch {
            #expect(error == .missing("feedToken"))
            #expect(!error.description.contains("tok_"))
        }
    }

    @Test func substitutionFillsOnlyDeclaredSlots() throws {
        let secrets = InMemoryPluginSecrets()
        try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        let settings = try ResolvedSettings.resolve(
            manifest: Self.manifest, plain: ["storeID": "a&b#c"], secrets: secrets)
        #expect(settings.secretValues == ["tok_9f8e7d6c"])
        let url = settings.substitute(
            url: "https://feeds.example.com/x.csv?token={feedToken}&store={storeID}&o={other}")
        #expect(url == "https://feeds.example.com/x.csv?token=tok_9f8e7d6c&store=a%26b%23c&o={other}")
        #expect(settings.substitute(header: "Bearer {feedToken}") == "Bearer tok_9f8e7d6c")
    }

    @Test func aValueCannotInjectAQueryOrAHost() throws {
        let secrets = InMemoryPluginSecrets()
        try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        let settings = try ResolvedSettings.resolve(
            manifest: Self.manifest, plain: ["storeID": "a&b=c"], secrets: secrets)
        #expect(
            settings.substitute(url: "https://feeds.example.com/s?id={storeID}")
                == "https://feeds.example.com/s?id=a%26b%3Dc")
        for value in ["../x", "..", "x/../../y", "@evil.example.net", "a b"] {
            let found = try ResolvedSettings.resolve(
                manifest: Self.manifest, plain: ["storeID": value], secrets: secrets)
            let url = found.substitute(url: "https://feeds.example.com/{storeID}")
            #expect(!url.dropFirst("https://feeds.example.com/".count).contains("/"), "\(value): \(url)")
            #expect(!url.contains("@") && !url.contains(" ") && !url.hasSuffix("/.."), "\(value): \(url)")
        }
        // A line break cannot reach a header.
        #expect(throws: PluginSettingsError.invalidValue("storeID")) {
            try ResolvedSettings.resolve(
                manifest: Self.manifest, plain: ["storeID": "a\r\nX-Evil: 1"], secrets: secrets)
        }
    }

    @Test func aValueIsNeverReadForSlotsItself() throws {
        let secrets = InMemoryPluginSecrets()
        try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        let settings = try ResolvedSettings.resolve(
            manifest: Self.manifest, plain: ["storeID": "{feedToken}"], secrets: secrets)
        #expect(settings.substitute(header: "{storeID}") == "{feedToken}")
    }

    @Test func anOptionalSettingWithNoValueFillsItsSlotWithNothing() throws {
        let secrets = InMemoryPluginSecrets()
        try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        let settings = try ResolvedSettings.resolve(manifest: Self.manifest, plain: [:], secrets: secrets)
        #expect(
            settings.substitute(url: "https://feeds.example.com/s?id={storeID}") == "https://feeds.example.com/s?id=")
    }

    @Test func theAccountNameIsNamespaced() {
        #expect(
            InMemoryPluginSecrets.account(plugin: "example-feed", key: "feedToken") == "plugin.example-feed.feedToken")
        let secrets = InMemoryPluginSecrets()
        #expect(throws: Never.self) { try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken") }
        #expect(secrets.accounts == ["plugin.example-feed.feedToken"])
    }

    @Test func aShortSecretIsRefused() {
        let secrets = InMemoryPluginSecrets()
        #expect(throws: PluginSecretError.tooShort(minimum: 6)) {
            try secrets.save("abc12", plugin: "example-feed", key: "feedToken")
        }
        #expect(throws: PluginSecretError.tooShort(minimum: 6)) {
            try secrets.save("   abc12   ", plugin: "example-feed", key: "feedToken")
        }
        #expect(!secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
    }

    @Test func inMemorySecretsRemoveAll() throws {
        let secrets = InMemoryPluginSecrets()
        try secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        try secrets.save("tok_other_one", plugin: "example-other", key: "feedToken")
        try secrets.removeAll(manifest: Self.manifest)
        #expect(secrets.accounts == ["plugin.example-other.feedToken"])
        try secrets.removeAll(manifest: Self.manifest)
    }

    @Test func aMissingSecretNeverCarriesAValueInItsText() {
        let secrets = InMemoryPluginSecrets()
        #expect(throws: PluginSecretError.missing(plugin: "example-feed", key: "feedToken")) {
            try secrets.secret(plugin: "example-feed", key: "feedToken")
        }
    }
}
