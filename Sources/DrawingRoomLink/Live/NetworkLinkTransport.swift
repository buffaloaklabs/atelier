import Foundation
import Network
import Synchronization

/// The Mac's connections to a headset over Network.framework (decision 519). A client's `.waiting` with a TLS status
/// is a failed handshake, cancelled at once, so a code is never tried twice; a wait without one is given
/// `LinkTLS.discoveryBound`. No test names it (`AnchoredViewerGuardTests`).
public final class NetworkLinkTransport: LinkConnecting {
    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.link.client")

    public init() {}

    public func connect(to peer: LinkPeer, key: PreSharedKey) async throws(LinkError) -> any ByteStream {
        let pairing = key.identity == PreSharedKey.pairingIdentity
        let name: String
        if pairing {
            guard let service = peer.pairingService else { throw .pairingNotOffered }
            name = service
        } else {
            name = peer.service
        }
        let kind: LinkServiceKind = pairing ? .pairing : .session
        let connection = NWConnection(
            to: .service(name: name, type: kind.serviceType, domain: "local.", interface: nil),
            using: LinkTLS.parameters(keys: [key]))
        let result: Result<any ByteStream, LinkError> = await withCheckedContinuation { continuation in
            let once = OneShot(continuation)
            let queue = self.queue
            connection.stateUpdateHandler = { state in
                let report = LinkTLS.report(state, metadata: connection.metadata(definition: NWProtocolTLS.definition))
                let verdict = LinkHandshake.verdict(report)
                switch verdict {
                case .usable:
                    once.resume(.success(NetworkByteStream(connection)))
                case .notYet:
                    queue.asyncAfter(deadline: .now() + LinkTLS.discoveryBound) {
                        if once.resume(.failure(.noHeadset)) { connection.cancel() }
                    }
                default:
                    if once.resume(.failure(LinkHandshake.clientError(for: verdict) ?? .transport("no connection"))) {
                        connection.cancel()
                    }
                }
            }
            connection.start(queue: queue)
        }
        return try result.get()
    }
}

/// Resumes a continuation once; later results are dropped.
final class OneShot<Value: Sendable>: Sendable {
    private let continuation: Mutex<CheckedContinuation<Value, Never>?>

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = Mutex(continuation)
    }

    /// Whether this call resumed it.
    @discardableResult
    func resume(_ value: Value) -> Bool {
        guard let continuation = continuation.withLock({ $0.take() }) else { return false }
        continuation.resume(returning: value)
        return true
    }
}

/// A `ByteStream` over a ready `NWConnection`.
final class NetworkByteStream: ByteStream {
    private let connection: NWConnection

    init(_ connection: NWConnection) {
        self.connection = connection
    }

    func write(_ data: Data) async throws(LinkError) {
        let error: NWError? = await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0) })
        }
        if let error { throw .transport(error.localizedDescription) }
    }

    func read(upTo maximum: Int) async throws(LinkError) -> Data {
        let result: Result<Data, LinkError> = await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max(1, maximum)) {
                data, _, isComplete, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: .success(data))
                } else if let error {
                    continuation.resume(returning: .failure(.transport(error.localizedDescription)))
                } else {
                    continuation.resume(returning: .success(Data()))
                    _ = isComplete
                }
            }
        }
        return try result.get()
    }

    func close() async {
        connection.cancel()
    }
}
