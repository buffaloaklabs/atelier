import Foundation
import Synchronization

/// A secret Drawing Room keeps for a service: its account name in the Keychain and its name for people (decision 447).
public enum SecretAccount: String, Sendable, CaseIterable, Equatable {
    case tripo = "tripo-api-key"
    case sketchfab = "sketchfab-api-token"

    /// The secret's name in a sentence: "Tripo API key".
    public var displayName: String {
        switch self {
        case .tripo: "Tripo API key"
        case .sketchfab: "Sketchfab API token"
        }
    }
}

/// Why a service's secret could not be read, saved or removed.
public enum SecretError: Error, Sendable, Equatable, CustomStringConvertible {
    /// No secret is saved for the account.
    case missing(SecretAccount)
    /// The person declined to let this program read the Keychain item, or the Keychain is locked.
    case denied(SecretAccount)
    /// Anything else the Keychain said, never with the secret.
    case failed(String)

    public var description: String {
        switch self {
        case .missing(let account):
            "No \(account.displayName) is saved. Enter one in Drawing Room's Settings."
        case .denied(let account):
            "The \(account.displayName) in the Keychain could not be read: access was not allowed, or the Keychain is locked."
        case .failed(let reason): "The Keychain could not be used: \(reason)"
        }
    }
}

/// Where Drawing Room keeps the services' secrets (decision 447): `KeychainSecretStore` in the app and the CLI, a
/// generic password per account. The secret is read when a call needs it and is never written to a file, a log or an
/// error. Settings asks only `hasSecret`, so it shows whether one is saved, never the secret.
public protocol SecretStore: Sendable {
    /// The account's secret, or `.missing` when none is saved.
    func secret(for account: SecretAccount) throws(SecretError) -> String
    /// Whether a secret is saved for the account, without reading it.
    func hasSecret(for account: SecretAccount) -> Bool
    /// Saves `secret`, replacing any saved before; an empty or blank one is refused.
    func save(_ secret: String, for account: SecretAccount) throws(SecretError)
    /// Removes the account's secret; removing none is not an error.
    func remove(for account: SecretAccount) throws(SecretError)
}

extension SecretStore {
    /// `secret` trimmed of surrounding whitespace and newlines, as pasted; nil when nothing is left.
    public static func trimmed(_ secret: String) -> String? {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// Secrets held in memory, for tests and the scripted services: nothing reaches the Keychain. Counts the reads.
public final class InMemorySecretStore: SecretStore {
    private let state: Mutex<(secrets: [SecretAccount: String], reads: Int)>

    public init(_ secrets: [SecretAccount: String] = [:]) {
        state = Mutex((secrets, 0))
    }

    /// A store holding a made-up Tripo key.
    public static func withMadeUpKey(_ value: String = "made-up-key") -> InMemorySecretStore {
        InMemorySecretStore([.tripo: value])
    }

    public var readCount: Int { state.withLock { $0.reads } }

    public func secret(for account: SecretAccount) throws(SecretError) -> String {
        let value = state.withLock { state -> String? in
            state.reads += 1
            return state.secrets[account]
        }
        guard let value else { throw .missing(account) }
        return value
    }

    public func hasSecret(for account: SecretAccount) -> Bool {
        state.withLock { $0.secrets[account] != nil }
    }

    public func save(_ secret: String, for account: SecretAccount) throws(SecretError) {
        guard let secret = Self.trimmed(secret) else { throw .failed("An empty \(account.displayName) is not saved.") }
        state.withLock { $0.secrets[account] = secret }
    }

    public func remove(for account: SecretAccount) throws(SecretError) {
        _ = state.withLock { $0.secrets.removeValue(forKey: account) }
    }
}
