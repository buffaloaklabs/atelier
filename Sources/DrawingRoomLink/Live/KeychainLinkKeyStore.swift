import AtelierCore
import Foundation
import Security

/// An end's pairing record in the Keychain (ruling 8): a generic password, accessible after first unlock on this
/// device only, holding the `PairingRecord` as JSON. No test names it (`AnchoredViewerGuardTests`).
public struct KeychainLinkKeyStore: LinkKeyStore {
    public static let mac = KeychainLinkKeyStore(service: "com.buffaloak.Atelier.Studio", account: "vision-link")
    public static let headset = KeychainLinkKeyStore(service: "com.buffaloak.Atelier.Vision", account: "mac-link")

    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    public struct Failure: Error, Sendable, Equatable {
        public var status: Int32
        public var message: String
    }

    private var identity: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func record() throws -> PairingRecord? {
        var query = identity
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Self.failure(status) }
        return try ContractCoding.decoder.decode(PairingRecord.self, from: data)
    }

    public func save(_ record: PairingRecord) throws {
        let data = try ContractCoding.encoder.encode(record)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrLabel as String: "Drawing Room: paired \(record.peerName)",
        ]
        let updated = SecItemUpdate(identity as CFDictionary, attributes as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw Self.failure(updated) }
        let added = SecItemAdd(identity.merging(attributes) { $1 } as CFDictionary, nil)
        guard added == errSecSuccess else { throw Self.failure(added) }
    }

    public func forget() throws {
        let status = SecItemDelete(identity as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.failure(status) }
    }

    private static func failure(_ status: OSStatus) -> Failure {
        Failure(status: status, message: (SecCopyErrorMessageString(status, nil) as String?) ?? "error \(status)")
    }
}
