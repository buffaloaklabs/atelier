import Foundation

/// A headset seen on the network: its session service and, while it offers pairing, its pairing service.
public struct LinkPeer: Sendable, Equatable, Hashable {
    public var id: UUID
    public var name: String
    /// Whether a pairing service with this ID is seen.
    public var offersPairing: Bool
    /// The session service's instance name.
    public var service: String
    /// The pairing service's instance name, while it is offered.
    public var pairingService: String?
    /// The link version the headset advertises (TXT `v`), when it says; the Mac refuses another before connecting.
    public var linkVersion: Int?

    public init(
        id: UUID, name: String, offersPairing: Bool, service: String, pairingService: String?,
        linkVersion: Int? = Int(FrameHeader.version)
    ) {
        self.id = id
        self.name = name
        self.offersPairing = offersPairing
        self.service = service
        self.pairingService = pairingService
        self.linkVersion = linkVersion
    }
}

/// What a headset's listeners advertise: its ID and its name.
public struct ServiceAdvert: Sendable, Equatable {
    public var id: UUID
    public var name: String

    public init(id: UUID, name: String) {
        self.id = id
        self.name = name
    }

    /// The instance name both services carry, the ID first so names may repeat.
    public var instanceName: String { "\(id.uuidString) \(name)" }
}

/// The headset's two listeners (decision 519): sessions under the paired key, pairing under the code alone.
public enum LinkServiceKind: Sendable, Equatable, Hashable {
    case session
    case pairing

    /// The Bonjour service type.
    public var serviceType: String {
        switch self {
        case .session: "_drawingroom._tcp"
        case .pairing: "_drawingroom-pair._tcp"
        }
    }
}

/// Decision 519's handshake, shared by the memory network and the live transport so both judge alike. Suites are raw
/// `UInt16`s here, since `Security` is imported only in `Live/`.
public enum LinkHandshake {
    /// TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256, the only suite allowed.
    public static let suites: [UInt16] = [0xCCAC]
    /// errSSLBadRecordMac: a wrong key, on the listener.
    public static let badRecordMac: Int32 = -9846
    /// errSSLPeerBadRecordMac: a wrong key, on the client.
    public static let peerBadRecordMac: Int32 = -9820
    /// errSSLUnknownPSKIdentity: an unknown identity, on both ends.
    public static let unknownIdentity: Int32 = -9864
    /// A listener ends a connection whose handshake has not finished by then (decision 530).
    public static let handshakeDeadline: Duration = .seconds(5)
    /// A listener takes at most this many connections at once, handshaking or open (decision 530).
    public static let maximumConnections = 8
    /// Each end gives the pairing exchange this long after the handshake (decision 530).
    public static let pairingDeadline: Duration = .seconds(10)
    /// A listener that is not ready by then has failed to start (decision 532).
    public static let listenerStartDeadline: Duration = .seconds(10)

    /// What a connection's state machine reported, as Network.framework reports it.
    public enum Report: Sendable, Equatable {
        case ready(suite: UInt16)
        case waiting(tlsStatus: Int32?)
        case failed(tlsStatus: Int32?)
        case cancelled
    }

    public enum Verdict: Sendable, Equatable {
        /// Ready on an allowed suite.
        case usable
        /// Ready on any other suite: cancel without reading or writing a byte.
        case refusedSuite(UInt16)
        /// A TLS status, from `.failed` or, on the client, from `.waiting`.
        case handshakeFailed(Int32)
        /// `.waiting` without a TLS status: no route yet.
        case notYet
        /// Failed without a TLS status, or cancelled: a reset or a timeout.
        case ended
    }

    public static func verdict(_ report: Report) -> Verdict {
        switch report {
        case .ready(let suite): suites.contains(suite) ? .usable : .refusedSuite(suite)
        case .waiting(let status?), .failed(let status?): .handshakeFailed(status)
        case .waiting(nil): .notYet
        case .failed(nil), .cancelled: .ended
        }
    }

    /// The error a client throws for a verdict that ends its attempt; nil for `usable` and `notYet`.
    public static func clientError(for verdict: Verdict) -> LinkError? {
        switch verdict {
        case .usable, .notYet: nil
        case .refusedSuite(let suite): .transport("the headset chose a cipher suite the link refuses, \(suite)")
        case .handshakeFailed: .handshakeFailed
        case .ended: .transport("the connection ended before the handshake finished")
        }
    }
}

/// A connection a listener took in, stamped with the epoch of the keys it was judged under (decision 530): usable, or
/// a handshake that failed with a TLS status (one try on the pairing listener). Connections refused for their suite,
/// or ended without a status, are not reported. `listenerFailed` says the listener of that epoch stopped working after
/// it was ready, as on a network change; the server starts it again (decision 532).
public enum IncomingConnection: Sendable {
    case accepted(any ByteStream, epoch: UInt64)
    case handshakeFailed(tlsStatus: Int32, epoch: UInt64)
    case listenerFailed(String, epoch: UInt64)
}

/// One of the headset's listeners.
public protocol LinkListening: Sendable {
    /// Starts listening and advertising, accepting only `keys`, and returns the epoch its connections carry. A start
    /// stops any listening before it.
    func start(kind: LinkServiceKind, keys: [PreSharedKey], advert: ServiceAdvert) async throws(LinkError) -> UInt64
    /// Replaces the keys accepted, ending every connection taken in under the old ones, and returns the new epoch.
    func update(keys: [PreSharedKey]) async throws(LinkError) -> UInt64
    /// Every connection taken in, for the listener's life, across starts and stops.
    var connections: AsyncStream<IncomingConnection> { get }
    /// Stops listening and ends every connection taken in.
    func stop() async
}

/// The Mac's side: a connection to a headset under a key.
public protocol LinkConnecting: Sendable {
    /// A pairing key (identity `pair`) reaches the pairing service, any other the session service.
    func connect(to peer: LinkPeer, key: PreSharedKey) async throws(LinkError) -> any ByteStream
}

/// The Mac's side: the headsets seen, each time they change.
public protocol LinkBrowsing: Sendable {
    func peers() -> AsyncStream<[LinkPeer]>
}
