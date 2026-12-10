import Foundation

/// The Mac's session with its paired headset (decision 523): one scene at a time, the models the headset lacks sent
/// when it asks. There is no automatic reconnect: when the link ends, `ended` says so, and the owner sends again.
public actor AnchoredLinkSession {
    private let channel: LinkChannel
    private var inbox: [LinkMessage] = []
    private var waiter: CheckedContinuation<LinkMessage?, Never>?
    private var endError: LinkError?
    private var isOver = false
    private var stopped = false
    private let endedContinuation: AsyncStream<LinkError?>.Continuation
    /// Yields once when the link ends: nil after `stop()`, else why.
    public nonisolated let ended: AsyncStream<LinkError?>

    init(channel: LinkChannel) {
        self.channel = channel
        (ended, endedContinuation) = AsyncStream.makeStream(of: LinkError?.self, bufferingPolicy: .bufferingNewest(1))
    }

    /// Starts reading what the headset sends.
    func begin() {
        Task { [channel] in
            while true {
                do {
                    let incoming = try await channel.receive()
                    if case .message(let message) = incoming {
                        self.deliver(message)
                    } else if case .model(_, let file) = incoming {
                        try? FileManager.default.removeItem(at: file)
                    }
                } catch {
                    self.end(error as? LinkError ?? .closed)
                    return
                }
            }
        }
    }

    /// Sends the scene, answers `needModels` from `files` (by digest), and returns when the headset says `shown`;
    /// throws `.refused` with the headset's words, or why the link ended.
    public func send(_ scene: SceneMessage, files: [String: URL]) async throws(LinkError) {
        if isOver { throw endError ?? .closed }
        try await channel.send(.scene(scene))
        var sent: Set<String> = []
        while true {
            guard let message = await next() else { throw endError ?? .closed }
            switch message {
            case .needModels(let digests):
                for digest in digests where sent.insert(digest).inserted {
                    guard let file = files[digest], scene.models.contains(where: { $0.digest == digest }) else {
                        throw .malformed("the headset asked for a model the scene does not name")
                    }
                    let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                        .intValue
                    try await channel.sendModel(ModelHeader(digest: digest, byteCount: size ?? 0), from: file)
                }
            case .shown(let sendID) where sendID == scene.sendID:
                return
            case .refused(let sendID, let reason) where sendID == nil || sendID == scene.sendID:
                throw .refused(reason)
            default:
                continue
            }
        }
    }

    /// Sends `stop` and closes; the headset keeps the scene.
    public func stop() async {
        guard !isOver else { return }
        stopped = true
        try? await channel.send(.stop)
        await channel.close()
        end(nil)
    }

    private func deliver(_ message: LinkMessage) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: message)
        } else {
            inbox.append(message)
        }
    }

    private func next() async -> LinkMessage? {
        if !inbox.isEmpty { return inbox.removeFirst() }
        if isOver { return nil }
        return await withCheckedContinuation { waiter = $0 }
    }

    private func end(_ error: LinkError?) {
        guard !isOver else { return }
        isOver = true
        endError = stopped ? nil : (error ?? .closed)
        endedContinuation.yield(endError)
        endedContinuation.finish()
        waiter?.resume(returning: nil)
        waiter = nil
    }
}

extension AnchoredLinkConnector {
    /// A session with the paired headset `peer` under `record`'s key.
    public static func connect(
        with record: PairingRecord, to peer: LinkPeer, via transport: any LinkConnecting, workFolder: URL
    ) async throws(LinkError) -> AnchoredLinkSession {
        let stream = try await transport.connect(to: peer, key: record.preSharedKey)
        let session = AnchoredLinkSession(channel: LinkChannel(stream: stream, workFolder: workFolder))
        await session.begin()
        return session
    }
}
