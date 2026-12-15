#if os(macOS)
    import AtelierListing
    import AtelierStudio
    import Foundation
    import Security
    import Testing

    /// The Keychain item's attributes (decision 447), built without touching the Keychain.
    struct KeychainItemTests {
        @Test func theItemIsAGenericPasswordOfTheStudio() {
            let item = KeychainItem(account: .tripo)
            #expect(item.identity[kSecClass as String] as? String == kSecClassGenericPassword as String)
            #expect(item.identity[kSecAttrService as String] as? String == "com.buffaloak.Atelier.Studio")
            #expect(item.identity[kSecAttrAccount as String] as? String == "tripo-api-key")
        }

        @Test func aNewItemIsThisDeviceOnlyAfterFirstUnlock() {
            let item = KeychainItem(account: .sketchfab).newItem(holding: "made-up-token")
            #expect(
                item[kSecAttrAccessible as String] as? String
                    == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
            #expect(item[kSecValueData as String] as? Data == Data("made-up-token".utf8))
            #expect(item[kSecAttrAccount as String] as? String == "sketchfab-api-token")
        }

        @Test func askingWhetherOneIsSavedReadsNoSecret() {
            let item = KeychainItem(account: .tripo)
            #expect(item.presenceQuery[kSecReturnData as String] == nil)
            #expect(item.presenceQuery[kSecReturnAttributes as String] as? Bool == true)
            #expect(item.secretQuery[kSecReturnData as String] as? Bool == true)
        }

        @Test func aPluginKeychainItemUsesTheNamespacedAccount() {
            let item = KeychainItem(plugin: "example-feed", key: "feedToken")
            #expect(item.identity[kSecAttrService as String] as? String == "com.buffaloak.Atelier.Studio")
            #expect(item.identity[kSecAttrAccount as String] as? String == "plugin.example-feed.feedToken")
            let created = item.newItem(holding: "tok_9f8e7d6c")
            #expect((created[kSecAttrLabel as String] as? String)?.contains("example-feed") == true)
            #expect(created[kSecValueData as String] as? Data == Data("tok_9f8e7d6c".utf8))
            // No query that searches or names the item carries the secret.
            for query in [item.identity, item.secretQuery, item.presenceQuery] {
                #expect(!"\(query)".contains("tok_9f8e7d6c"))
            }
            #expect(!"\(item.update(holding: "other").keys)".contains("other"))
        }
    }
#endif
