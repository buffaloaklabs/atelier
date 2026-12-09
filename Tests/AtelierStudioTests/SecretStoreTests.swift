import AtelierStudio
import Testing

/// `InMemorySecretStore`, the stand-in for the Keychain (decision 447), and the sentences a missing key gives.
struct SecretStoreTests {
    @Test func aSavedSecretIsReadTrimmedAndRemoved() throws {
        let store = InMemorySecretStore()
        #expect(!store.hasSecret(for: .tripo))
        try store.save("  made-up-key\n", for: .tripo)
        #expect(store.hasSecret(for: .tripo))
        #expect(!store.hasSecret(for: .sketchfab))
        #expect(try store.secret(for: .tripo) == "made-up-key")
        #expect(store.readCount == 1)
        try store.remove(for: .tripo)
        #expect(!store.hasSecret(for: .tripo))
        try store.remove(for: .tripo)
    }

    @Test func aMissingSecretSaysWhereToEnterIt() {
        let store = InMemorySecretStore()
        #expect(throws: SecretError.missing(.tripo)) { _ = try store.secret(for: .tripo) }
        #expect(
            SecretError.missing(.tripo).description
                == "No Tripo API key is saved. Enter one in Drawing Room's Settings.")
        #expect(SecretError.missing(.sketchfab).description.contains("Sketchfab API token"))
    }

    @Test func aBlankSecretIsNotSaved() {
        let store = InMemorySecretStore()
        #expect(throws: SecretError.self) { try store.save(" \n", for: .tripo) }
        #expect(!store.hasSecret(for: .tripo))
    }

    @Test func accountsAreTheKeychainNames() {
        #expect(SecretAccount.tripo.rawValue == "tripo-api-key")
        #expect(SecretAccount.sketchfab.rawValue == "sketchfab-api-token")
    }
}
