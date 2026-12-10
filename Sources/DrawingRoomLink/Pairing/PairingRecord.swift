import Foundation

/// A pre-shared key and the identity that names it in the TLS handshake.
public struct PreSharedKey: Sendable, Equatable {
    /// The identity a pairing handshake uses.
    public static let pairingIdentity = "pair"

    public var identity: String
    public var key: Data

    public init(identity: String, key: Data) {
        self.identity = identity
        self.key = key
    }
}

/// What each end keeps after pairing: the other end, and the 32-byte key they share under `keyID` (decision 524).
public struct PairingRecord: Codable, Sendable, Equatable {
    public var peerID: UUID
    public var peerName: String
    public var keyID: UUID
    public var key: Data

    public init(peerID: UUID, peerName: String, keyID: UUID, key: Data) {
        self.peerID = peerID
        self.peerName = peerName
        self.keyID = keyID
        self.key = key
    }

    /// A peer's name is at most this many characters (decision 530).
    public static let maximumNameLength = 64

    /// Whether `name` may name a peer: not empty and at most `maximumNameLength` characters.
    public static func isAcceptableName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= maximumNameLength
    }

    /// The session's key: identity the key ID, in upper-case UUID form.
    public var preSharedKey: PreSharedKey {
        PreSharedKey(identity: keyID.uuidString, key: key)
    }
}
