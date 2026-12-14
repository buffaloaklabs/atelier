import Foundation
import Network
import Synchronization

/// One of the headset's listeners over Network.framework (decisions 519 and 530), advertised on Bonjour as its kind's
/// service type with TXT keys `id` and `v` (ruling 10). A connection ready on an allowed suite is accepted; one ready
/// on any other suite is cancelled without a byte read or written; one that fails with a TLS status is reported as a
/// failed handshake; one that ends without a status is not reported. Each connection carries the epoch of the keys it
/// was judged under. Its state changes are judged by `ListenerStateJudge`: a DNS-SD error, waiting or failed, ends it,
/// and the server makes a new one (decision 861). A connection that has not finished its handshake within
/// `LinkHandshake.handshakeDeadline` is ended, at most `LinkHandshake.maximumConnections` are taken at once, and a stop
/// or new keys end every connection taken in. No test names it (`AnchoredViewerGuardTests`).
public final class NetworkLinkListener: LinkListening {
    private struct Setup {
        var kind: LinkServiceKind
        var advert: ServiceAdvert
    }

    private struct State {
        var setup: Setup?
        var listener: NWListener?
        var epoch: UInt64 = 0
        /// Every connection taken in and not yet ended, handshaking or open.
        var connections: [ObjectIdentifier: NWConnection] = [:]
    }

    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.link.listener")
    private let state = Mutex(State())
    private let continuation: AsyncStream<IncomingConnection>.Continuation
    public let connections: AsyncStream<IncomingConnection>

    public init() {
        (connections, continuation) = AsyncStream.makeStream(of: IncomingConnection.self)
    }

    public func start(
        kind: LinkServiceKind, keys: [PreSharedKey], advert: ServiceAdvert
    ) async throws(LinkError) -> UInt64 {
        await stop()
        let listener: NWListener
        do {
            listener = try NWListener(using: LinkTLS.parameters(keys: keys))
        } catch {
            throw .transport(error.localizedDescription)
        }
        listener.service = NWListener.Service(
            name: advert.instanceName, type: kind.serviceType, domain: nil,
            txtRecord: NWTXTRecord(["id": advert.id.uuidString, "v": LinkTLS.linkVersion]))
        // Recorded before it is ready, so a stop while it starts cancels it.
        let epoch = state.withLock { state in
            state.epoch += 1
            state.setup = Setup(kind: kind, advert: advert)
            state.listener = listener
            return state.epoch
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.take(connection, epoch: epoch)
        }
        let continuation = self.continuation
        let ready = Mutex(false)
        let started: Result<Void, LinkError> = await withCheckedContinuation { waiting in
            let once = OneShot(waiting)
            listener.stateUpdateHandler = { [weak self] state in
                let wasReady = ready.withLock { $0 }
                switch ListenerStateJudge.verdict(LinkTLS.listenerReport(state), wasReady: wasReady) {
                case .ready:
                    ready.withLock { $0 = true }
                    once.resume(.success(()))
                case .keepRunning:
                    break
                case .failed(let trouble):
                    // While starting, the start fails (decision 530). Once ready, it is reported and this listener is
                    // cancelled, so the server makes a new one: a listener whose Bonjour connection died never comes
                    // back by itself (decisions 532 and 861).
                    if !once.resume(.failure(.listenerUnavailable(trouble))) {
                        continuation.yield(.listenerFailed(trouble, epoch: epoch))
                    }
                    self?.cancel(listener)
                case .cancelled:
                    once.resume(.failure(.transport("the listener was stopped while it started")))
                }
            }
            listener.start(queue: queue)
            // A start not ready in time has failed, so it cannot hold the server's listeners for good (decision 532).
            let deadline = Double(LinkHandshake.listenerStartDeadline.components.seconds)
            queue.asyncAfter(deadline: .now() + deadline) {
                once.resume(.failure(.transport("the listener did not start in time")))
            }
        }
        do {
            try started.get()
        } catch {
            cancel(listener)
            throw error
        }
        return epoch
    }

    /// A listener's keys are fixed when it starts, so new keys start it again under the same name, ending every
    /// connection taken in under the old.
    public func update(keys: [PreSharedKey]) async throws(LinkError) -> UInt64 {
        guard let setup = state.withLock({ $0.setup }) else { throw .transport("the listener is not running") }
        return try await start(kind: setup.kind, keys: keys, advert: setup.advert)
    }

    public func stop() async {
        let (listener, connections) = state.withLock { state in
            defer {
                // A new epoch, so nothing the stopped listener reports late is taken for a later one's (decision 532).
                state.epoch += 1
                state.setup = nil
                state.listener = nil
                state.connections = [:]
            }
            return (state.listener, Array(state.connections.values))
        }
        listener?.cancel()
        for connection in connections {
            connection.cancel()
        }
    }

    /// Forgets `listener` if it is still the current one, and cancels it.
    private func cancel(_ listener: NWListener) {
        state.withLock { state in
            if state.listener === listener {
                state.listener = nil
                state.setup = nil
            }
        }
        listener.cancel()
    }

    private func take(_ connection: NWConnection, epoch: UInt64) {
        let id = ObjectIdentifier(connection)
        let admitted = state.withLock { state in
            guard state.epoch == epoch, state.connections.count < LinkHandshake.maximumConnections else {
                return false
            }
            state.connections[id] = connection
            return true
        }
        guard admitted else {
            connection.cancel()
            return
        }
        let reported = Mutex(false)
        let first: @Sendable () -> Bool = {
            reported.withLock { done in
                defer { done = true }
                return !done
            }
        }
        let continuation = self.continuation
        connection.stateUpdateHandler = { [weak self] state in
            let report = LinkTLS.report(state, metadata: connection.metadata(definition: NWProtocolTLS.definition))
            switch LinkHandshake.verdict(report) {
            case .usable:
                if first() { continuation.yield(.accepted(NetworkByteStream(connection), epoch: epoch)) }
            case .handshakeFailed(let status):
                if first() { continuation.yield(.handshakeFailed(tlsStatus: status, epoch: epoch)) }
                connection.cancel()
            case .refusedSuite:
                _ = first()
                connection.cancel()
            case .notYet:
                break
            case .ended:
                _ = first()
                self?.state.withLock { _ = $0.connections.removeValue(forKey: id) }
                connection.cancel()
            }
        }
        connection.start(queue: queue)
        let deadline = Double(LinkHandshake.handshakeDeadline.components.seconds)
        queue.asyncAfter(deadline: .now() + deadline) {
            // A handshake still unfinished at the deadline is ended (decision 530).
            if first() { connection.cancel() }
        }
    }
}
