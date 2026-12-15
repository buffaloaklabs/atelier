import AtelierCore
import Foundation
import Synchronization

/// The account name a plugin setting's secret lives under: `plugin.<id>.<key>` (decision 916). The id and the key are
/// validated names, so the account cannot collide with a service's (`tripo-api-key`) or another plugin's.
public enum PluginSecretAccount {
    public static func name(plugin: String, key: String) -> String { "plugin.\(plugin).\(key)" }
}

/// Why a plugin's secret could not be read, saved or removed. No case carries the value.
public enum PluginSecretError: Error, Sendable, Equatable, CustomStringConvertible {
    case missing(plugin: String, key: String)
    case denied(plugin: String, key: String)
    case tooShort(minimum: Int)
    /// Anything else the store said, never with the secret.
    case failed(String)

    public var description: String {
        switch self {
        case .missing(let plugin, let key): "No value is saved for \(key) of the plugin \(plugin)."
        case .denied(let plugin, let key):
            "The value of \(key) of the plugin \(plugin) could not be read: access was not allowed, or the secret store is locked."
        case .tooShort(let minimum): "A secret needs at least \(minimum) characters."
        case .failed(let reason): "The secret could not be kept: \(reason)"
        }
    }
}

/// Where a plugin's secrets live (decision 916): the macOS login keychain in the app and the CLI, as `plugin.<id>.<key>`, and memory
/// in every test. A secret is read when a run needs it and is never written to a file, a log or an error.
public protocol PluginSecretStore: Sendable {
    func secret(plugin: String, key: String) throws(PluginSecretError) -> String
    /// Whether one is saved, without reading it.
    func hasSecret(plugin: String, key: String) -> Bool
    /// Saves `secret`, trimmed; one shorter than `SecretRedactor.minimumSecretLength` is refused, since a short value
    /// could not be redacted without mangling ordinary text.
    func save(_ secret: String, plugin: String, key: String) throws(PluginSecretError)
    /// Removes it; removing none is not an error.
    func remove(plugin: String, key: String) throws(PluginSecretError)
}

extension PluginSecretStore {
    public static func account(plugin: String, key: String) -> String {
        PluginSecretAccount.name(plugin: plugin, key: key)
    }

    /// `secret` trimmed, or `tooShort`.
    public static func checked(_ secret: String) throws(PluginSecretError) -> String {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= SecretRedactor.minimumSecretLength else {
            throw .tooShort(minimum: SecretRedactor.minimumSecretLength)
        }
        return trimmed
    }

    /// Removes every secret `manifest` declares.
    public func removeAll(manifest: PluginManifest) throws(PluginSecretError) {
        for setting in manifest.settings where setting.secret {
            try remove(plugin: manifest.id, key: setting.key)
        }
    }
}

/// Secrets held in memory, for tests and scripted launches: nothing reaches the keychain.
public final class InMemoryPluginSecrets: PluginSecretStore {
    private struct State {
        var secrets: [String: String] = [:]
        var failingRemovals = 0
    }

    private let state: Mutex<State>

    public init(_ secrets: [String: String] = [:]) {
        state = Mutex(State(secrets: secrets))
    }

    /// The next `times` calls to `remove` fail, then removal works: for the resumable-removal tests.
    public func failRemovals(times: Int) {
        state.withLock { $0.failingRemovals = times }
    }

    /// The accounts held, for tests that check nothing is left.
    public var accounts: [String] { state.withLock { $0.secrets.keys.sorted() } }

    public func secret(plugin: String, key: String) throws(PluginSecretError) -> String {
        guard let value = state.withLock({ $0.secrets[Self.account(plugin: plugin, key: key)] }) else {
            throw .missing(plugin: plugin, key: key)
        }
        return value
    }

    public func hasSecret(plugin: String, key: String) -> Bool {
        state.withLock { $0.secrets[Self.account(plugin: plugin, key: key)] != nil }
    }

    public func save(_ secret: String, plugin: String, key: String) throws(PluginSecretError) {
        let value = try Self.checked(secret)
        state.withLock { $0.secrets[Self.account(plugin: plugin, key: key)] = value }
    }

    public func remove(plugin: String, key: String) throws(PluginSecretError) {
        let failed = state.withLock { state -> Bool in
            if state.failingRemovals > 0 {
                state.failingRemovals -= 1
                return true
            }
            state.secrets.removeValue(forKey: Self.account(plugin: plugin, key: key))
            return false
        }
        if failed { throw .failed("the store refused the removal") }
    }
}
