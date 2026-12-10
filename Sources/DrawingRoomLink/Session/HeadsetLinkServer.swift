import Foundation

/// What the headset's link server tells its app.
public enum HeadsetLinkEvent: Sendable, Equatable {
    case paired(macName: String)
    /// A wrong code or key on the pairing listener, and the tries left before the lockout.
    case pairingFailed(triesLeft: Int)
    case pairingLocked
    case connected(macName: String)
    case disconnected
    case stopped
}

/// The headset's end of the link (decisions 519 and 524): a session listener holding only the paired Mac's key (none,
/// and no listener, while unpaired), and a pairing listener holding only `pair` with the code shown, running only
/// while a code is offered.
public actor HeadsetLinkServer {
    private let identity: ServiceAdvert
    private let sessionListener: any LinkListening
    private let pairingListener: any LinkListening
    private let keys: any LinkKeyStore
    private let workFolder: URL
    private var generator: ClosureGenerator
    private var gate = PairingGate()
    private var sessionRunning = false
    private var pairingRunning = false
    private var tasks: [Task<Void, Never>] = []
    private let continuation: AsyncStream<HeadsetLinkEvent>.Continuation
    public nonisolated let events: AsyncStream<HeadsetLinkEvent>

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, workFolder: URL, random: @escaping @Sendable () -> UInt64
    ) {
        self.identity = identity
        self.sessionListener = sessionListener
        self.pairingListener = pairingListener
        self.keys = keys
        self.workFolder = workFolder
        generator = ClosureGenerator(source: random)
        (events, continuation) = AsyncStream.makeStream(of: HeadsetLinkEvent.self)
    }

    public var pairingState: PairingGate { gate }

    /// Starts the session listener when a Mac is paired, and takes in both listeners' connections.
    public func start() async throws(LinkError) {
        let sessions = sessionListener.connections
        let pairings = pairingListener.connections
        tasks.append(
            Task { [weak self] in
                for await connection in sessions {
                    await self?.handleSession(connection)
                }
            })
        tasks.append(
            Task { [weak self] in
                for await connection in pairings {
                    await self?.handlePairing(connection)
                }
            })
        if let record = try? keys.record() {
            try await sessionListener.start(kind: .session, keys: [record.preSharedKey], advert: identity)
            sessionRunning = true
        }
    }

    /// A new code, with the pairing listener holding it alone.
    public func offerPairing() async -> PairingCode {
        let code = PairingCode.random(using: &generator)
        gate.offer(code)
        if pairingRunning {
            await pairingListener.update(keys: [code.preSharedKey])
        } else {
            pairingRunning =
                (try? await pairingListener.start(
                    kind: .pairing, keys: [code.preSharedKey], advert: identity)) != nil
        }
        return code
    }

    public func endPairing() async {
        gate.end()
        await stopPairingListener()
    }

    public func stop() async {
        gate.end()
        await stopPairingListener()
        if sessionRunning {
            await sessionListener.stop()
            sessionRunning = false
        }
        for task in tasks {
            task.cancel()
        }
        tasks = []
        continuation.yield(.stopped)
    }

    private func stopPairingListener() async {
        guard pairingRunning else { return }
        pairingRunning = false
        await pairingListener.stop()
    }

    private func handlePairing(_ connection: IncomingConnection) async {
        switch connection {
        case .handshakeFailed:
            guard gate.isOffered else { return }
            gate.handshakeFailed()
            if gate.isLocked {
                await stopPairingListener()
                continuation.yield(.pairingLocked)
            } else {
                continuation.yield(.pairingFailed(triesLeft: PairingGate.maximumFailures - gate.failures))
            }
        case .accepted(let stream):
            guard gate.isOffered else {
                await stream.close()
                return
            }
            await pair(over: stream)
        }
    }

    /// Sends a new key, and keeps it once the Mac says it took it.
    private func pair(over stream: any ByteStream) async {
        let channel = LinkChannel(stream: stream, workFolder: workFolder)
        defer { Task { await channel.close() } }
        var key = Data()
        for _ in 0..<4 {
            withUnsafeBytes(of: generator.next().bigEndian) { key.append(contentsOf: $0) }
        }
        var uuidBytes = [UInt8]()
        for _ in 0..<2 {
            withUnsafeBytes(of: generator.next().bigEndian) { uuidBytes.append(contentsOf: $0) }
        }
        uuidBytes[6] = uuidBytes[6] & 0x0F | 0x40
        uuidBytes[8] = uuidBytes[8] & 0x3F | 0x80
        let keyID = uuidBytes.withUnsafeBytes { UUID(uuid: $0.load(as: uuid_t.self)) }
        let offered = PairingRecord(peerID: identity.id, peerName: identity.name, keyID: keyID, key: key)
        do {
            try await channel.send(.pairingKey(offered))
            guard case .message(.paired(let macID, let macName)) = try await channel.receive() else { return }
            let record = PairingRecord(peerID: macID, peerName: macName, keyID: keyID, key: key)
            try keys.save(record)
            gate.end()
            await stopPairingListener()
            if sessionRunning {
                await sessionListener.update(keys: [record.preSharedKey])
            } else {
                try await sessionListener.start(kind: .session, keys: [record.preSharedKey], advert: identity)
                sessionRunning = true
            }
            continuation.yield(.paired(macName: macName))
        } catch {
            return
        }
    }

    /// Until scenes arrive (Task 2.5), a session is accepted and closed.
    private func handleSession(_ connection: IncomingConnection) async {
        guard case .accepted(let stream) = connection else { return }
        let name = (try? keys.record())?.peerName ?? ""
        continuation.yield(.connected(macName: name))
        await stream.close()
        continuation.yield(.disconnected)
    }
}

/// A `RandomNumberGenerator` over a closure, so the server's codes and keys can be seeded in tests.
struct ClosureGenerator: RandomNumberGenerator, Sendable {
    let source: @Sendable () -> UInt64

    mutating func next() -> UInt64 {
        source()
    }
}
