import Foundation

/// What the headset's link server tells its app.
public enum HeadsetLinkEvent: Sendable, Equatable {
    case paired(macName: String)
    /// A wrong code or key on the pairing listener, and the tries left before the lockout.
    case pairingFailed(triesLeft: Int)
    case pairingLocked
    case connected(macName: String)
    case disconnected
    /// A scene with every model in the cache.
    case scene(CompleteScene)
    /// The Mac ended the session; the scene stays.
    case stopped
}

/// A scene the headset can show: the message, and each item's model file in the cache, by item ID.
public struct CompleteScene: Sendable, Equatable {
    public var message: SceneMessage
    public var modelFiles: [String: URL]

    public init(message: SceneMessage, modelFiles: [String: URL]) {
        self.message = message
        self.modelFiles = modelFiles
    }
}

/// The headset's end of the link (decisions 519 and 524): a session listener holding only the paired Mac's key (none,
/// and no listener, while unpaired), and a pairing listener holding only `pair` with the code shown, running only
/// while a code is offered. A newer session from the paired Mac replaces the older (ruling 11). On a scene it asks for
/// the models the cache lacks, stores each as it arrives, pinned with the scene's own and the `pin` set, and once all
/// are there yields `.scene` and answers `shown`; a model the cache refuses is answered `refused`, with why. A link
/// that ends leaves `lastComplete` as it was.
public actor HeadsetLinkServer {
    private let identity: ServiceAdvert
    private let sessionListener: any LinkListening
    private let pairingListener: any LinkListening
    private let keys: any LinkKeyStore
    private let cache: ModelCache
    private let workFolder: URL
    private var generator: ClosureGenerator
    private var gate = PairingGate()
    private var sessionRunning = false
    private var pairingRunning = false
    private var tasks: [Task<Void, Never>] = []
    private var session: ActiveSession?
    private var pinned: Set<String> = []
    public private(set) var lastComplete: CompleteScene?
    private let continuation: AsyncStream<HeadsetLinkEvent>.Continuation
    public nonisolated let events: AsyncStream<HeadsetLinkEvent>

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, cache: ModelCache, workFolder: URL, random: @escaping @Sendable () -> UInt64
    ) {
        self.identity = identity
        self.sessionListener = sessionListener
        self.pairingListener = pairingListener
        self.keys = keys
        self.cache = cache
        self.workFolder = workFolder
        generator = ClosureGenerator(source: random)
        (events, continuation) = AsyncStream.makeStream(of: HeadsetLinkEvent.self)
    }

    public var pairingState: PairingGate { gate }

    /// Models never dropped from the cache besides the shown scene's: the saved last scene's (Task 4.3).
    public func pin(_ digests: Set<String>) async {
        pinned = digests
    }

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
        if let session {
            self.session = nil
            session.task.cancel()
            await session.channel.close()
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

    /// A session connection replaces the one before it.
    private func handleSession(_ connection: IncomingConnection) async {
        guard case .accepted(let stream) = connection else { return }
        if let old = session {
            session = nil
            old.task.cancel()
            await old.channel.close()
        }
        let id = UUID()
        let channel = LinkChannel(stream: stream, workFolder: workFolder)
        let task: Task<Void, Never> = Task { [weak self] in
            await self?.serve(channel, id: id)
        }
        session = ActiveSession(id: id, channel: channel, task: task)
        continuation.yield(.connected(macName: (try? keys.record())?.peerName ?? ""))
    }

    private func serve(_ channel: LinkChannel, id: UUID) async {
        var pending: SceneMessage?
        defer {
            if session?.id == id {
                session = nil
                continuation.yield(.disconnected)
            }
        }
        while true {
            let incoming: LinkIncoming
            do {
                incoming = try await channel.receive()
            } catch {
                await channel.close()
                return
            }
            switch incoming {
            case .message(.scene(let scene)):
                pending = scene
                let missing = await cache.missing(scene.models.map(\.digest))
                guard (try? await channel.send(.needModels(digests: missing))) != nil else { return }
                if missing.isEmpty {
                    pending = nil
                    _ = await complete(scene, on: channel)
                }
            case .model(let header, let file):
                guard let scene = pending, scene.models.contains(where: { $0.digest == header.digest }) else {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                let keep = Set(scene.models.map(\.digest)).union(pinned)
                do {
                    _ = try await cache.store(file, digest: header.digest, pinned: keep)
                } catch {
                    try? FileManager.default.removeItem(at: file)
                    pending = nil
                    let words = Self.words(for: error, scene: scene, digest: header.digest)
                    guard (try? await channel.send(.refused(sendID: scene.sendID, reason: words))) != nil else {
                        return
                    }
                    continue
                }
                if await cache.missing(scene.models.map(\.digest)).isEmpty {
                    pending = nil
                    _ = await complete(scene, on: channel)
                }
            case .message(.stop):
                if session?.id == id {
                    session = nil
                    continuation.yield(.stopped)
                }
                await channel.close()
                return
            case .message:
                continue
            }
        }
    }

    /// Yields the scene with its models' files and answers `shown`; false when a model has left the cache.
    private func complete(_ scene: SceneMessage, on channel: LinkChannel) async -> Bool {
        var files: [String: URL] = [:]
        for model in scene.models {
            guard let url = await cache.url(for: model.digest) else {
                try? await channel.send(
                    .refused(sendID: scene.sendID, reason: "A model left the Vision Pro's cache. Send again."))
                return false
            }
            files[model.itemID] = url
        }
        let complete = CompleteScene(message: scene, modelFiles: files)
        lastComplete = complete
        continuation.yield(.scene(complete))
        try? await channel.send(.shown(sendID: scene.sendID))
        return true
    }

    /// Why the cache refused a model, in words for the Mac.
    static func words(for error: ModelCacheError, scene: SceneMessage, digest: String) -> String {
        let item = scene.models.first { $0.digest == digest }?.itemID ?? "a piece"
        switch error {
        case .tooLarge(let bytes):
            let megabytes = (Double(bytes) / 1_048_576).rounded()
            return "The model of \(item) is \(Int(megabytes)) MB, more than the Vision Pro's model cache holds."
        case .full:
            return "The Vision Pro's model cache is full of models it must keep, so it cannot take \(item)'s."
        case .digestMismatch:
            return "The model of \(item) arrived damaged. Send again."
        case .io(let words):
            return "The Vision Pro could not keep the model of \(item): \(words)"
        }
    }
}

/// The session being served.
struct ActiveSession {
    var id: UUID
    var channel: LinkChannel
    var task: Task<Void, Never>
}

/// A `RandomNumberGenerator` over a closure, so the server's codes and keys can be seeded in tests.
struct ClosureGenerator: RandomNumberGenerator, Sendable {
    let source: @Sendable () -> UInt64

    mutating func next() -> UInt64 {
        source()
    }
}
