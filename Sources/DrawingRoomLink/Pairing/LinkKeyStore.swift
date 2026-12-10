import Foundation
import Synchronization

/// Where an end keeps its one pairing record: the Keychain live, memory in tests.
public protocol LinkKeyStore: Sendable {
    func record() throws -> PairingRecord?
    func save(_ record: PairingRecord) throws
    func forget() throws
}

/// A key store in memory.
public final class MemoryLinkKeyStore: LinkKeyStore {
    private let stored: Mutex<PairingRecord?>

    public init(_ record: PairingRecord? = nil) {
        stored = Mutex(record)
    }

    public func record() -> PairingRecord? {
        stored.withLock { $0 }
    }

    public func save(_ record: PairingRecord) {
        stored.withLock { $0 = record }
    }

    public func forget() {
        stored.withLock { $0 = nil }
    }
}
