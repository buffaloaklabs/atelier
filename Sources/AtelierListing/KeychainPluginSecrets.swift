#if os(macOS)
    import AtelierStudio
    import Foundation
    import Security

    /// A plugin's secrets in the macOS Keychain (decision 916): one generic password per setting, service
    /// `com.buffaloak.Atelier.Studio` and account `plugin.<id>.<key>`, after the Tripo key's pattern (decision 447). No
    /// test creates one (`noTestReachesTheKeychain`).
    public struct KeychainPluginSecrets: PluginSecretStore {
        public init() {}

        public func secret(plugin: String, key: String) throws(PluginSecretError) -> String {
            var result: CFTypeRef?
            let status = SecItemCopyMatching(
                KeychainItem(plugin: plugin, key: key).secretQuery as CFDictionary, &result)
            switch status {
            case errSecSuccess:
                guard let data = result as? Data, let text = String(data: data, encoding: .utf8),
                    case let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
                else { throw .missing(plugin: plugin, key: key) }
                return trimmed
            case errSecItemNotFound: throw .missing(plugin: plugin, key: key)
            case errSecAuthFailed, errSecUserCanceled, errSecInteractionNotAllowed:
                throw .denied(plugin: plugin, key: key)
            default: throw .failed(Self.message(status))
            }
        }

        public func hasSecret(plugin: String, key: String) -> Bool {
            var result: CFTypeRef?
            return SecItemCopyMatching(
                KeychainItem(plugin: plugin, key: key).presenceQuery as CFDictionary, &result) == errSecSuccess
        }

        public func save(_ secret: String, plugin: String, key: String) throws(PluginSecretError) {
            let value = try Self.checked(secret)
            let item = KeychainItem(plugin: plugin, key: key)
            let updated = SecItemUpdate(item.identity as CFDictionary, item.update(holding: value) as CFDictionary)
            if updated == errSecSuccess { return }
            guard updated == errSecItemNotFound else {
                throw updated == errSecAuthFailed || updated == errSecUserCanceled
                    ? .denied(plugin: plugin, key: key) : .failed(Self.message(updated))
            }
            let status = SecItemAdd(item.newItem(holding: value) as CFDictionary, nil)
            guard status == errSecSuccess else { throw .failed(Self.message(status)) }
        }

        public func remove(plugin: String, key: String) throws(PluginSecretError) {
            let status = SecItemDelete(KeychainItem(plugin: plugin, key: key).identity as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw status == errSecAuthFailed || status == errSecUserCanceled
                    ? .denied(plugin: plugin, key: key) : .failed(Self.message(status))
            }
        }

        private static func message(_ status: OSStatus) -> String {
            (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)"
        }
    }
#endif
