#if os(macOS)
    import AtelierStudio
    import Foundation
    import Security

    /// The Keychain item that holds an account's secret (decision 447): a generic password with service
    /// `com.buffaloak.Atelier.Studio` and the account's name, marked accessible after first unlock on this device only.
    /// The app and the CLI share it, so it lives in the login keychain rather than the data protection keychain, which
    /// needs an entitlement the unsigned CLI cannot have; the login keychain does not sync and does not enforce the
    /// mark, and macOS may ask before another program reads the item.
    public struct KeychainItem: Sendable, Equatable {
        public static let service = "com.buffaloak.Atelier.Studio"

        public let service: String
        public let account: SecretAccount

        public init(account: SecretAccount, service: String = KeychainItem.service) {
            self.service = service
            self.account = account
        }

        /// The attributes that name the item, for a search, an update or a removal.
        public var identity: [String: Any] {
            [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account.rawValue,
            ]
        }

        /// The attributes of a new item holding `secret`.
        public func newItem(holding secret: String) -> [String: Any] {
            var item = identity
            item[kSecValueData as String] = Data(secret.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            item[kSecAttrLabel as String] = "Drawing Room: \(account.displayName)"
            return item
        }

        /// A search for the item's secret.
        public var secretQuery: [String: Any] {
            var query = identity
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            return query
        }

        /// A search for the item's attributes alone, which reads no secret and so asks nothing of the person.
        public var presenceQuery: [String: Any] {
            var query = identity
            query[kSecReturnAttributes as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            return query
        }
    }

    /// The services' secrets in the macOS Keychain (decision 447). No test creates one (`noTestReachesTheKeychain`).
    public struct KeychainSecretStore: SecretStore {
        public init() {}

        public func secret(for account: SecretAccount) throws(SecretError) -> String {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(KeychainItem(account: account).secretQuery as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let data = result as? Data, let secret = String(data: data, encoding: .utf8),
                    let trimmed = Self.trimmed(secret)
                else { throw .missing(account) }
                return trimmed
            case errSecItemNotFound: throw .missing(account)
            case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed: throw .denied(account)
            default: throw .failed(Self.message(status))
            }
        }

        public func hasSecret(for account: SecretAccount) -> Bool {
            var result: CFTypeRef?
            return SecItemCopyMatching(KeychainItem(account: account).presenceQuery as CFDictionary, &result)
                == errSecSuccess
        }

        public func save(_ secret: String, for account: SecretAccount) throws(SecretError) {
            guard let secret = Self.trimmed(secret) else {
                throw .failed("An empty \(account.displayName) is not saved.")
            }
            let item = KeychainItem(account: account)
            // Replacing removes the old item first, so the new one carries this build's attributes.
            let removed = SecItemDelete(item.identity as CFDictionary)
            guard removed == errSecSuccess || removed == errSecItemNotFound else {
                throw removed == errSecAuthFailed || removed == errSecUserCanceled
                    ? .denied(account) : .failed(Self.message(removed))
            }
            let status = SecItemAdd(item.newItem(holding: secret) as CFDictionary, nil)
            guard status == errSecSuccess else { throw .failed(Self.message(status)) }
        }

        public func remove(for account: SecretAccount) throws(SecretError) {
            let status = SecItemDelete(KeychainItem(account: account).identity as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw status == errSecAuthFailed || status == errSecUserCanceled
                    ? .denied(account) : .failed(Self.message(status))
            }
        }

        private static func message(_ status: OSStatus) -> String {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
        }
    }
#endif
