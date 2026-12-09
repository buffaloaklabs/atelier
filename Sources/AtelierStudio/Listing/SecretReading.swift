import Foundation
import Synchronization

/// Why a service's key could not be read.
public enum SecretError: Error, Sendable, Equatable, CustomStringConvertible {
    /// No reference is set in the generation settings.
    case noReference
    /// The setting is not a 1Password reference.
    case notAReference
    /// 1Password's `op` command is not installed or not found.
    case cliMissing
    /// 1Password did not answer: locked, signed out, or Touch ID not approved in time.
    case locked
    /// Anything else `op` said, with any echo of the secret removed.
    case failed(String)

    public var description: String {
        switch self {
        case .noReference: "No 1Password reference is set for the key. Set one in Settings."
        case .notAReference: "The key's setting is not a 1Password reference (op://vault/item/field)."
        case .cliMissing:
            "1Password's command-line tool, op, was not found. Install it and turn on its app integration."
        case .locked: "1Password did not answer. Unlock 1Password and try again."
        case .failed(let reason): "1Password could not read the key: \(reason)"
        }
    }
}

/// Reads a secret by its reference at the moment a call needs it (decision 442): `OnePasswordSecretReader` in the app
/// and the CLI. The secret is never written to a file, the Keychain, a log or an error.
public protocol SecretReading: Sendable {
    func secret(at reference: String) async throws(SecretError) -> String
}

/// A made-up secret for tests: answers every reference with `value`, counting the reads.
public final class StandInSecrets: SecretReading {
    public let value: String
    private let reads = Mutex(0)

    public init(value: String = "made-up-key") {
        self.value = value
    }

    public var readCount: Int { reads.withLock { $0 } }

    public func secret(at reference: String) async throws(SecretError) -> String {
        reads.withLock { $0 += 1 }
        return value
    }
}
