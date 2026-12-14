import Foundation
import Synchronization

/// Listeners, browsing and connections in memory, reporting what decision 519 saw: the right identity and key give
/// `.ready(suite: 0xCCAC)` on both ends; a known identity with the wrong key gives the client `.waiting(tlsStatus:
/// -9820)` (not `.failed`) and the listener `.failed(tlsStatus: -9846)`; an unknown identity gives `.waiting(-9864)`
/// and `.failed(-9864)`. Both ends pass these through `LinkHandshake.verdict`, as the live transport does, so the
/// client throws `.handshakeFailed` and the listener yields `.handshakeFailed(tlsStatus:)`. A listener's connections
/// carry the epoch of the keys they were judged under, and a stop or new keys end the connections it took in
/// (decision 530). `hold(_:)` parks the next handshake or listener start until the test releases it.
public final class MemoryLinkNetwork: LinkConnecting, LinkBrowsing {
    /// One connection attempt's reports, the listener's nil when no listener was reached.
    public struct Attempt: Sendable, Equatable {
        public var kind: LinkServiceKind
        public var client: LinkHandshake.Report
        public var listener: LinkHandshake.Report?
    }

    /// Where a hold parks.
    public enum HoldPoint: Sendable, Equatable, Hashable {
        /// A handshake, after the listener's keys and epoch are read and before its result.
        case handshake
        /// A listener's start, before it listens.
        case listenerStart
    }

    /// A parked handshake or start, released by the test.
    public final class Hold: Sendable {
        private struct State {
            var parked = false
            var released = false
            var parkWaiters: [CheckedContinuation<Void, Never>] = []
            var releaseWaiter: CheckedContinuation<Void, Never>?
        }

        private let state = Mutex(State())

        /// Returns once something is parked here.
        public func waitUntilParked() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let parked = state.withLock { state in
                    if !state.parked { state.parkWaiters.append(continuation) }
                    return state.parked
                }
                if parked { continuation.resume() }
            }
        }

        /// Lets what is parked go on.
        public func release() {
            let waiter = state.withLock { state in
                state.released = true
                defer { state.releaseWaiter = nil }
                return state.releaseWaiter
            }
            waiter?.resume()
        }

        func park() async {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let (waiters, released) = state.withLock { state in
                    state.parked = true
                    if !state.released { state.releaseWaiter = continuation }
                    defer { state.parkWaiters = [] }
                    return (state.parkWaiters, state.released)
                }
                for waiter in waiters { waiter.resume() }
                if released { continuation.resume() }
            }
        }
    }

    struct Registration {
        var kind: LinkServiceKind
        var keys: [PreSharedKey]
        var advert: ServiceAdvert
        var epoch: UInt64
        var continuation: AsyncStream<IncomingConnection>.Continuation
        var accepted: [MemoryByteStream] = []
    }

    private struct State {
        var listeners: [UUID: Registration] = [:]
        var browsers: [UUID: AsyncStream<[LinkPeer]>.Continuation] = [:]
        var negotiatedSuite: UInt16 = 0xCCAC
        var resetNext = false
        var attempts: [Attempt] = []
        var holds: [HoldPoint: Hold] = [:]
        var advertisedVersion = Int(FrameHeader.version)
        var refusedStarts = 0
        var refusedStartTrouble = ListenerTrouble.localNetworkDenied("Local network access was denied (made up).")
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

    /// The link version every peer advertises; a test sets another to see the Mac refuse it.
    public var advertisedVersion: Int {
        get { state.withLock { $0.advertisedVersion } }
        set { state.withLock { $0.advertisedVersion = newValue } }
    }

    /// The next connection ends with `.cancelled` on both ends, before any handshake.
    public func resetBeforeHandshake() {
        state.withLock { $0.resetNext = true }
    }

    /// Parks the next handshake or listener start at `point` until the hold is released.
    public func hold(_ point: HoldPoint) -> Hold {
        let hold = Hold()
        state.withLock { $0.holds[point] = hold }
        return hold
    }

    /// The next `count` listener starts fail with `trouble`, by default as a start refused local network access does.
    public func refuseListenerStarts(
        _ count: Int,
        trouble: ListenerTrouble = .localNetworkDenied("Local network access was denied (made up).")
    ) {
        state.withLock { state in
            state.refusedStarts = count
            state.refusedStartTrouble = trouble
        }
    }

    /// Every running listener of `kind` for `advertID` stops working, as on a network change: it stops advertising,
    /// ends its connections and reports `listenerFailed` with its epoch (decision 532).
    public func failListeners(
        kind: LinkServiceKind, advertID: UUID, trouble: ListenerTrouble = .other("The network changed.")
    ) async {
        let failed = state.withLock { state in
            let ids = state.listeners.filter { $0.value.kind == kind && $0.value.advert.id == advertID }.map(\.key)
            let removed = ids.compactMap { state.listeners.removeValue(forKey: $0) }
            Self.announce(state)
            return removed
        }
        for registration in failed {
            for stream in registration.accepted { await stream.cut() }
            registration.continuation.yield(.listenerFailed(trouble, epoch: registration.epoch))
        }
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

    /// How many listeners of `kind` for `advertID` run.
    public func listenerCount(kind: LinkServiceKind, advertID: UUID) -> Int {
        state.withLock { state in
            state.listeners.values.filter { $0.kind == kind && $0.advert.id == advertID }.count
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
        // The handshake's start: the listener's keys and epoch as they are now.
        let start: Result<Start, LinkError> = state.withLock { state in
            guard
                let (id, registration) = state.listeners.first(where: {
                    $0.value.kind == kind && $0.value.advert.id == peer.id
                })
            else { return .failure(kind == .pairing ? .pairingNotOffered : .noHeadset) }
            let reset = state.resetNext
            state.resetNext = false
            return .success(
                Start(
                    listenerID: id, registration: registration, suite: state.negotiatedSuite, reset: reset,
                    hold: state.holds.removeValue(forKey: .handshake)))
        }
        let begun = try start.get()
        if let hold = begun.hold { await hold.park() }
        let registration = begun.registration
        let client: LinkHandshake.Report
        let listener: LinkHandshake.Report
        if begun.reset {
            (client, listener) = (.cancelled, .cancelled)
        } else if let known = registration.keys.first(where: { $0.identity == key.identity }) {
            if known.key == key.key {
                (client, listener) = (.ready(suite: begun.suite), .ready(suite: begun.suite))
            } else {
                client = .waiting(tlsStatus: LinkHandshake.peerBadRecordMac)
                listener = .failed(tlsStatus: LinkHandshake.badRecordMac)
            }
        } else {
            client = .waiting(tlsStatus: LinkHandshake.unknownIdentity)
            listener = .failed(tlsStatus: LinkHandshake.unknownIdentity)
        }
        let clientVerdict = LinkHandshake.verdict(client)
        let outcome: Result<any ByteStream, LinkError> = state.withLock { state in
            state.attempts.append(Attempt(kind: kind, client: client, listener: listener))
            switch LinkHandshake.verdict(listener) {
            case .handshakeFailed(let status):
                registration.continuation.yield(.handshakeFailed(tlsStatus: status, epoch: registration.epoch))
            case .usable where clientVerdict == .usable:
                let (mac, headset) = MemoryByteStream.pair()
                state.listeners[begun.listenerID]?.accepted.append(headset)
                registration.continuation.yield(.accepted(headset, epoch: registration.epoch))
                return .success(mac)
            default:
                break
            }
            return .failure(LinkHandshake.clientError(for: clientVerdict) ?? .transport("no handshake"))
        }
        return try outcome.get()
    }

    /// A handshake's start.
    private struct Start {
        var listenerID: UUID
        var registration: Registration
        var suite: UInt16
        var reset: Bool
        var hold: Hold?
    }

    func register(_ id: UUID, _ registration: Registration) async throws(LinkError) -> [MemoryByteStream] {
        if let hold = state.withLock({ $0.holds.removeValue(forKey: .listenerStart) }) { await hold.park() }
        let refused: ListenerTrouble? = state.withLock { state in
            guard state.refusedStarts > 0 else { return nil }
            state.refusedStarts -= 1
            return state.refusedStartTrouble
        }
        if let refused { throw .listenerUnavailable(refused) }
        return state.withLock { state in
            let ended = state.listeners[id]?.accepted ?? []
            state.listeners[id] = registration
            Self.announce(state)
            return ended
        }
    }

    func update(_ id: UUID, keys: [PreSharedKey], epoch: UInt64) -> [MemoryByteStream]? {
        state.withLock { state in
            guard let ended = state.listeners[id]?.accepted else { return nil }
            state.listeners[id]?.keys = keys
            state.listeners[id]?.epoch = epoch
            state.listeners[id]?.accepted = []
            return ended
        }
    }

    func unregister(_ id: UUID) -> [MemoryByteStream] {
        state.withLock { state in
            guard let removed = state.listeners.removeValue(forKey: id) else { return [] }
            Self.announce(state)
            return removed.accepted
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
                    pairingService: nil, linkVersion: state.advertisedVersion)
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
    private let epochs = Mutex<UInt64>(0)
    private let continuation: AsyncStream<IncomingConnection>.Continuation
    public let connections: AsyncStream<IncomingConnection>

    init(network: MemoryLinkNetwork) {
        self.network = network
        (connections, continuation) = AsyncStream.makeStream(of: IncomingConnection.self)
    }

    public func start(
        kind: LinkServiceKind, keys: [PreSharedKey], advert: ServiceAdvert
    ) async throws(LinkError) -> UInt64 {
        let epoch = nextEpoch()
        let ended = try await network.register(
            id,
            MemoryLinkNetwork.Registration(
                kind: kind, keys: keys, advert: advert, epoch: epoch, continuation: continuation))
        for stream in ended { await stream.cut() }
        return epoch
    }

    public func update(keys: [PreSharedKey]) async throws(LinkError) -> UInt64 {
        let epoch = nextEpoch()
        guard let ended = network.update(id, keys: keys, epoch: epoch) else {
            throw .transport("the listener is not running")
        }
        for stream in ended { await stream.cut() }
        return epoch
    }

    public func stop() async {
        for stream in network.unregister(id) { await stream.cut() }
    }

    private func nextEpoch() -> UInt64 {
        epochs.withLock { epoch in
            epoch += 1
            return epoch
        }
    }
}
