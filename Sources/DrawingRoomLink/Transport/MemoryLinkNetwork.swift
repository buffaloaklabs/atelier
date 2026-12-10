import Foundation
import Synchronization

/// Listeners, browsing and connections in memory, reporting what decision 519 saw: the right identity and key give
/// `.ready(suite: 0xCCAC)` on both ends; a known identity with the wrong key gives the client `.waiting(tlsStatus:
/// -9820)` (not `.failed`) and the listener `.failed(tlsStatus: -9846)`; an unknown identity gives `.waiting(-9864)`
/// and `.failed(-9864)`. Both ends pass these through `LinkHandshake.verdict`, as the live transport does, so the
/// client throws `.handshakeFailed` and the listener yields `.handshakeFailed(tlsStatus:)`.
public final class MemoryLinkNetwork: LinkConnecting, LinkBrowsing {
    /// One connection attempt's reports, the listener's nil when no listener was reached.
    public struct Attempt: Sendable, Equatable {
        public var kind: LinkServiceKind
        public var client: LinkHandshake.Report
        public var listener: LinkHandshake.Report?
    }

    struct Registration {
        var kind: LinkServiceKind
        var keys: [PreSharedKey]
        var advert: ServiceAdvert
        var continuation: AsyncStream<IncomingConnection>.Continuation
    }

    private struct State {
        var listeners: [UUID: Registration] = [:]
        var browsers: [UUID: AsyncStream<[LinkPeer]>.Continuation] = [:]
        var negotiatedSuite: UInt16 = 0xCCAC
        var resetNext = false
        var attempts: [Attempt] = []
        var chunk = 65_536
    }

    private let state = Mutex(State())

    public init() {}

    /// A new listener on this network.
    public func listener() -> MemoryLinkListener {
        MemoryLinkListener(network: self)
    }

    /// The suite every handshake settles on: 0xCCAC, or a plain suite to see both ends refuse it.
    public var negotiatedSuite: UInt16 {
        get { state.withLock { $0.negotiatedSuite } }
        set { state.withLock { $0.negotiatedSuite = newValue } }
    }

    /// The next connection ends with `.cancelled` on both ends, before any handshake.
    public func resetBeforeHandshake() {
        state.withLock { $0.resetNext = true }
    }

    /// Every connection attempt's reports, in order.
    public var attempts: [Attempt] {
        state.withLock { $0.attempts }
    }

    /// The identities a running listener of `kind` for `advertID` accepts; nil when none runs.
    public func identities(kind: LinkServiceKind, advertID: UUID) -> [String]? {
        state.withLock { state in
            state.listeners.values.first { $0.kind == kind && $0.advert.id == advertID }?.keys.map(\.identity)
        }
    }

    public func peers() -> AsyncStream<[LinkPeer]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [LinkPeer].self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        state.withLock { state in
            state.browsers[id] = continuation
            continuation.yield(Self.peers(in: state))
        }
        continuation.onTermination = { [weak self] _ in
            self?.state.withLock { _ = $0.browsers.removeValue(forKey: id) }
        }
        return stream
    }

    public func connect(to peer: LinkPeer, key: PreSharedKey) async throws(LinkError) -> any ByteStream {
        try await connect(
            to: peer, key: key, service: key.identity == PreSharedKey.pairingIdentity ? .pairing : .session)
    }

    /// A connection to the service of `kind`, whatever the key: as a stranger aiming at either service would.
    public func connect(
        to peer: LinkPeer, key: PreSharedKey, service kind: LinkServiceKind
    ) async throws(LinkError) -> any ByteStream {
        let outcome: Result<any ByteStream, LinkError> = state.withLock { state in
            guard let registration = state.listeners.values.first(where: { $0.kind == kind && $0.advert.id == peer.id })
            else { return .failure(kind == .pairing ? .pairingNotOffered : .noHeadset) }
            let client: LinkHandshake.Report
            let listener: LinkHandshake.Report
            if state.resetNext {
                state.resetNext = false
                (client, listener) = (.cancelled, .cancelled)
            } else if let known = registration.keys.first(where: { $0.identity == key.identity }) {
                if known.key == key.key {
                    (client, listener) = (.ready(suite: state.negotiatedSuite), .ready(suite: state.negotiatedSuite))
                } else {
                    client = .waiting(tlsStatus: LinkHandshake.peerBadRecordMac)
                    listener = .failed(tlsStatus: LinkHandshake.badRecordMac)
                }
            } else {
                client = .waiting(tlsStatus: LinkHandshake.unknownIdentity)
                listener = .failed(tlsStatus: LinkHandshake.unknownIdentity)
            }
            state.attempts.append(Attempt(kind: kind, client: client, listener: listener))
            let clientVerdict = LinkHandshake.verdict(client)
            switch LinkHandshake.verdict(listener) {
            case .handshakeFailed(let status):
                registration.continuation.yield(.handshakeFailed(tlsStatus: status))
            case .usable where clientVerdict == .usable:
                let (mac, headset) = MemoryByteStream.pair(chunk: state.chunk)
                registration.continuation.yield(.accepted(headset))
                return .success(mac)
            default:
                break
            }
            return .failure(LinkHandshake.clientError(for: clientVerdict) ?? .transport("no handshake"))
        }
        return try outcome.get()
    }

    func register(_ id: UUID, _ registration: Registration) {
        state.withLock { state in
            state.listeners[id] = registration
            Self.announce(state)
        }
    }

    func update(_ id: UUID, keys: [PreSharedKey]) {
        state.withLock { $0.listeners[id]?.keys = keys }
    }

    func unregister(_ id: UUID) {
        state.withLock { state in
            guard state.listeners.removeValue(forKey: id) != nil else { return }
            Self.announce(state)
        }
    }

    private static func announce(_ state: State) {
        let peers = peers(in: state)
        for continuation in state.browsers.values {
            continuation.yield(peers)
        }
    }

    private static func peers(in state: State) -> [LinkPeer] {
        var byID: [UUID: LinkPeer] = [:]
        for registration in state.listeners.values {
            let advert = registration.advert
            var peer =
                byID[advert.id]
                ?? LinkPeer(
                    id: advert.id, name: advert.name, offersPairing: false, service: advert.instanceName,
                    pairingService: nil)
            if registration.kind == .pairing {
                peer.offersPairing = true
                peer.pairingService = advert.instanceName
            }
            byID[advert.id] = peer
        }
        return byID.values.sorted { $0.id.uuidString < $1.id.uuidString }
    }
}

/// A listener on a `MemoryLinkNetwork`.
public final class MemoryLinkListener: LinkListening {
    private let network: MemoryLinkNetwork
    private let id = UUID()
    private let continuation: AsyncStream<IncomingConnection>.Continuation
    public let connections: AsyncStream<IncomingConnection>

    init(network: MemoryLinkNetwork) {
        self.network = network
        (connections, continuation) = AsyncStream.makeStream(of: IncomingConnection.self)
    }

    public func start(kind: LinkServiceKind, keys: [PreSharedKey], advert: ServiceAdvert) async throws(LinkError) {
        network.register(
            id, MemoryLinkNetwork.Registration(kind: kind, keys: keys, advert: advert, continuation: continuation))
    }

    public func update(keys: [PreSharedKey]) async {
        network.update(id, keys: keys)
    }

    public func stop() async {
        network.unregister(id)
    }
}
