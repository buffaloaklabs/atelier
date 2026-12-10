import Foundation
import Network
import Synchronization

/// One of the headset's listeners over Network.framework (decision 519), advertised on Bonjour as its kind's service
/// type with TXT keys `id` and `v` (ruling 10). A connection ready on an allowed suite is accepted; one ready on any
/// other suite is cancelled without a byte read or written; one that fails with a TLS status is reported as a failed
/// handshake; one that ends without a status is not reported. No test names it (`AnchoredViewerGuardTests`).
public final class NetworkLinkListener: LinkListening {
    private struct Setup {
        var kind: LinkServiceKind
        var keys: [PreSharedKey]
        var advert: ServiceAdvert
    }

    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.link.listener")
    private let state = Mutex<(setup: Setup?, listener: NWListener?)>((nil, nil))
    private let continuation: AsyncStream<IncomingConnection>.Continuation
    public let connections: AsyncStream<IncomingConnection>

    public init() {
        (connections, continuation) = AsyncStream.makeStream(of: IncomingConnection.self)
    }

    public func start(kind: LinkServiceKind, keys: [PreSharedKey], advert: ServiceAdvert) async throws(LinkError) {
        await stop()
        let setup = Setup(kind: kind, keys: keys, advert: advert)
        let listener: NWListener
        do {
            listener = try NWListener(using: LinkTLS.parameters(keys: keys))
        } catch {
            throw .transport(error.localizedDescription)
        }
        listener.service = NWListener.Service(
            name: advert.instanceName, type: kind.serviceType, domain: nil,
            txtRecord: NWTXTRecord(["id": advert.id.uuidString, "v": LinkTLS.linkVersion]))
        let continuation = self.continuation
        let queue = self.queue
        listener.newConnectionHandler = { connection in
            Self.judge(connection, on: queue, into: continuation)
        }
        let started: Result<Void, LinkError> = await withCheckedContinuation { waiting in
            let once = OneShot(waiting)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: once.resume(.success(()))
                case .failed(let error): once.resume(.failure(.transport(error.localizedDescription)))
                case .cancelled: once.resume(.failure(.transport("the listener was cancelled")))
                default: break
                }
            }
            listener.start(queue: queue)
        }
        try started.get()
        self.state.withLock { $0 = (setup, listener) }
    }

    /// A listener's keys are fixed when it starts, so new keys start it again under the same name.
    public func update(keys: [PreSharedKey]) async {
        guard let setup = state.withLock({ $0.setup }) else { return }
        try? await start(kind: setup.kind, keys: keys, advert: setup.advert)
    }

    public func stop() async {
        let listener = state.withLock { state in
            defer { state = (nil, nil) }
            return state.listener
        }
        listener?.cancel()
    }

    private static func judge(
        _ connection: NWConnection, on queue: DispatchQueue,
        into continuation: AsyncStream<IncomingConnection>.Continuation
    ) {
        let reported = Mutex(false)
        connection.stateUpdateHandler = { state in
            let report = LinkTLS.report(state, metadata: connection.metadata(definition: NWProtocolTLS.definition))
            let verdict = LinkHandshake.verdict(report)
            let first = {
                reported.withLock { done in
                    defer { done = true }
                    return !done
                }
            }
            switch verdict {
            case .usable:
                if first() { continuation.yield(.accepted(NetworkByteStream(connection))) }
            case .handshakeFailed(let status):
                if first() { continuation.yield(.handshakeFailed(tlsStatus: status)) }
                connection.cancel()
            case .refusedSuite:
                _ = first()
                connection.cancel()
            case .notYet:
                break
            case .ended:
                _ = first()
                connection.cancel()
            }
        }
        connection.start(queue: queue)
    }
}
