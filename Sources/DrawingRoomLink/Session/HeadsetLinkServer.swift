import CryptoKit
import Foundation

/// What the headset's link server tells its app.
public enum HeadsetLinkEvent: Sendable, Equatable {
    case paired(macName: String)
    /// A wrong code or key on the pairing listener, and the tries left before the lockout.
    case pairingFailed(triesLeft: Int)
    case pairingLocked
    /// A listener failed to start, or stopped working: why, in words.
    case listenerFailed(String)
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

/// The headset's end of the link (decisions 519, 524 and 530): a session listener holding only the paired Mac's key
/// (none, and no listener, while unpaired), and a pairing listener holding only `pair` with the code shown, running
/// only while a code is offered. Every start, update and stop of a listener runs one at a time, and a connection is
/// honored only under the epoch of the listener's current keys. One pairing exchange runs at a time, given
/// `LinkHandshake.pairingDeadline`. A newer session from the paired Mac replaces the older (ruling 11). On a scene it
/// asks for the models the cache lacks, stores each as it arrives, pinned with the scene's own, the shown scene's and
/// the `pin` set, and once all are there yields `.scene` and answers `shown`; a model the cache refuses is answered
/// `refused`, with why. A link that ends leaves `lastComplete` as it was. The server may be stopped and started again.
public actor HeadsetLinkServer {
    private let identity: ServiceAdvert
    private let sessionListener: any LinkListening
    private let pairingListener: any LinkListening
    private let keys: any LinkKeyStore
    private let cache: ModelCache
    private let workFolder: URL
    private var generator: ClosureGenerator
    private var gate = PairingGate()
    /// The epoch of each listener's current keys; nil while it is not running.
    private var sessionEpoch: UInt64?
    private var pairingEpoch: UInt64?
    private var loopsStarted = false
    private var listenersBusy = false
    private var listenerWaiters: [CheckedContinuation<Void, Never>] = []
    /// The pairing exchange under way, at most one.
    private var pairingTask: (id: UUID, task: Task<Void, Never>)?
    private var session: ActiveSession?
    private var pinned: Set<String> = []
    public private(set) var lastComplete: CompleteScene?
    private let continuation: AsyncStream<HeadsetLinkEvent>.Continuation
    public nonisolated let events: AsyncStream<HeadsetLinkEvent>

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, cache: ModelCache, workFolder: URL, random: @escaping @Sendable () -> UInt64
    ) {
        // `random` makes the six-digit codes alone, so tests can seed them; keys come from the system.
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

    /// Starts the session listener when a Mac is paired. Each listener's connections are read for the server's life,
    /// so a stop and a start again work.
    public func start() async throws(LinkError) {
        if !loopsStarted {
            loopsStarted = true
            let sessions = sessionListener.connections
            let pairings = pairingListener.connections
            Task { [weak self] in
                for await connection in sessions {
                    await self?.handleSession(connection)
                }
            }
            Task { [weak self] in
                for await connection in pairings {
                    await self?.handlePairing(connection)
                }
            }
        }
        guard let record = try? keys.record() else { return }
        await lockListeners()
        defer { unlockListeners() }
        guard sessionEpoch == nil else { return }
        do {
            sessionEpoch = try await sessionListener.start(
                kind: .session, keys: [record.preSharedKey], advert: identity)
        } catch {
            continuation.yield(.listenerFailed(Self.words(error)))
            throw error
        }
    }

    /// A new code, with the pairing listener holding it alone; throws, offering none, when the listener cannot
    /// start.
    public func offerPairing() async throws(LinkError) -> PairingCode {
        await lockListeners()
        defer { unlockListeners() }
        let code = PairingCode.random(using: &generator)
        gate.offer(code)
        pairingTask?.task.cancel()
        do {
            if pairingEpoch != nil {
                pairingEpoch = try await pairingListener.update(keys: [code.preSharedKey])
            } else {
                pairingEpoch = try await pairingListener.start(
                    kind: .pairing, keys: [code.preSharedKey], advert: identity)
            }
        } catch {
            gate.end()
            pairingEpoch = nil
            await pairingListener.stop()
            continuation.yield(.listenerFailed(Self.words(error)))
            throw error
        }
        return code
    }

    public func endPairing() async {
        await lockListeners()
        defer { unlockListeners() }
        gate.end()
        pairingTask?.task.cancel()
        await stopPairingListener()
    }

    /// Stops both listeners and the session; `start()` starts again.
    public func stop() async {
        await lockListeners()
        defer { unlockListeners() }
        gate.end()
        pairingTask?.task.cancel()
        await stopPairingListener()
        if sessionEpoch != nil {
            sessionEpoch = nil
            await sessionListener.stop()
        }
        await closeSession()
    }

    /// Waits for the listeners' turn, so one start, update or stop runs at a time.
    private func lockListeners() async {
        guard listenersBusy else {
            listenersBusy = true
            return
        }
        await withCheckedContinuation { listenerWaiters.append($0) }
    }

    /// Hands the listeners' turn to the next waiting, if any.
    private func unlockListeners() {
        if listenerWaiters.isEmpty {
            listenersBusy = false
        } else {
            listenerWaiters.removeFirst().resume()
        }
    }

    /// Stops the pairing listener; the caller holds the listeners' turn.
    private func stopPairingListener() async {
        pairingEpoch = nil
        await pairingListener.stop()
    }

    private func closeSession() async {
        guard let session else { return }
        self.session = nil
        session.task.cancel()
        await session.channel.close()
    }

    private func handlePairing(_ connection: IncomingConnection) async {
        switch connection {
        case .handshakeFailed(_, let epoch):
            guard gate.isOffered, epoch == pairingEpoch else { return }
            gate.handshakeFailed()
            if gate.isLocked {
                await lockListeners()
                if gate.isLocked { await stopPairingListener() }
                unlockListeners()
                continuation.yield(.pairingLocked)
            } else {
                continuation.yield(.pairingFailed(triesLeft: PairingGate.maximumFailures - gate.failures))
            }
        case .accepted(let stream, let epoch):
            guard gate.isOffered, epoch == pairingEpoch, pairingTask == nil else {
                await stream.close()
                return
            }
            let id = UUID()
            pairingTask = (
                id,
                Task { [weak self] in
                    await self?.pair(over: stream, epoch: epoch, id: id)
                }
            )
        case .listenerFailed(let words):
            continuation.yield(.listenerFailed(words))
        }
    }

    /// Sends a new key, and keeps it once the Mac says it took it, within `LinkHandshake.pairingDeadline`.
    private func pair(over stream: any ByteStream, epoch: UInt64, id: UUID) async {
        defer { if pairingTask?.id == id { pairingTask = nil } }
        let channel = LinkChannel(stream: stream, limits: .pairing, workFolder: workFolder)
        let deadline = Task {
            try? await Task.sleep(for: LinkHandshake.pairingDeadline)
            await channel.close()
        }
        defer {
            deadline.cancel()
            Task { await channel.close() }
        }
        // The session key comes from the system's generator, never from `random`, which makes only the code.
        let key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let keyID = UUID()
        let offered = PairingRecord(peerID: identity.id, peerName: identity.name, keyID: keyID, key: key)
        let macID: UUID
        let macName: String
        do {
            try await channel.send(.pairingKey(offered))
            let answer = try await channel.receive()
            if case .model(_, let file) = answer { try? FileManager.default.removeItem(at: file) }
            guard case .message(.paired(let id, let name)) = answer, PairingRecord.isAcceptableName(name) else {
                return
            }
            (macID, macName) = (id, name)
        } catch {
            return
        }
        await lockListeners()
        defer { unlockListeners() }
        // A new code, an end of pairing or a stop while the Mac answered ends this pairing unsaved.
        guard !Task.isCancelled, gate.isOffered, epoch == pairingEpoch else { return }
        let record = PairingRecord(peerID: macID, peerName: macName, keyID: keyID, key: key)
        do {
            try keys.save(record)
        } catch {
            return
        }
        gate.end()
        await stopPairingListener()
        // The Mac paired before, if any, loses its session with its key.
        await closeSession()
        do {
            if sessionEpoch != nil {
                sessionEpoch = try await sessionListener.update(keys: [record.preSharedKey])
            } else {
                sessionEpoch = try await sessionListener.start(
                    kind: .session, keys: [record.preSharedKey], advert: identity)
            }
        } catch {
            sessionEpoch = nil
            continuation.yield(.listenerFailed(Self.words(error)))
        }
        continuation.yield(.paired(macName: macName))
    }

    static func words(_ error: LinkError) -> String {
        switch error {
        case .transport(let words), .refused(let words), .malformed(let words): words
        default: String(describing: error)
        }
    }

    /// A session connection replaces the one before it.
    private func handleSession(_ connection: IncomingConnection) async {
        if case .listenerFailed(let words) = connection { continuation.yield(.listenerFailed(words)) }
        guard case .accepted(let stream, let epoch) = connection else { return }
        guard epoch == sessionEpoch else {
            await stream.close()
            return
        }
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
                // The scene's own models, the shown scene's and the saved scene's stay (decision 525).
                let shown = lastComplete?.message.models.map(\.digest) ?? []
                let keep = Set(scene.models.map(\.digest)).union(shown).union(pinned)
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
