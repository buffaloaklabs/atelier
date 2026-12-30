import AtelierCore
import CryptoKit
import Foundation

/// What the headset's link server tells its app.
public enum HeadsetLinkEvent: Sendable, Equatable {
    case paired(macName: String)
    /// A wrong code or key on the pairing listener, and the tries left before the lockout.
    case pairingFailed(triesLeft: Int)
    case pairingLocked
    /// A listener failed to start, or stopped working, and why (decision 861).
    case listenerFailed(ListenerTrouble)
    /// What `listenerFailed` said no longer holds: the session listener runs again (decision 861), or with no Mac
    /// paired the pairing listener does (decision 1625).
    case listening
    case connected(macName: String)
    case disconnected
    /// A scene with every model in the cache.
    case scene(CompleteScene)
    /// A scene this build cannot read, refused to the Mac with `HeadsetLinkServer.newerBuildWords` (decision 861).
    case sceneUnreadable
    /// The Mac ended the session; the scene stays.
    case stopped
    /// The Mac says where a change stands, or what may be spent (decision 2107).
    case change(MacChange)
}

/// A scene the headset can show: the message, each item's model file in the cache, by item ID, and each image file
/// the scene lists that is in the image cache, by `SurfaceImage.fileName` (decision 843).
public struct CompleteScene: Sendable, Equatable {
    public var message: SceneMessage
    public var modelFiles: [String: URL]
    public var imageFiles: [String: URL]
    /// Why each image the headset dropped is not shown, in words for the headset's panel (decision 843, as amended).
    public var imageProblems: [String]

    public init(
        message: SceneMessage, modelFiles: [String: URL], imageFiles: [String: URL] = [:],
        imageProblems: [String] = []
    ) {
        self.message = message
        self.modelFiles = modelFiles
        self.imageFiles = imageFiles
        self.imageProblems = imageProblems
    }
}

/// The headset's end of the link (decisions 519, 524 and 530): a session listener holding only the paired Mac's key
/// (none, and no listener, while unpaired), and a pairing listener holding only `pair` with the code shown, running
/// only while a code is offered. Every start, update and stop of a listener runs one at a time, and a connection is
/// honored only under the epoch of the listener's current keys. One pairing exchange runs at a time, given
/// `LinkHandshake.pairingDeadline`. A newer session from the paired Mac replaces the older (ruling 11). On a scene it
/// asks for the models the cache lacks, stores each as it arrives, pinned with the scene's own, the shown scene's and
/// the `pin` set, and once all are there yields `.scene` and answers `shown`; a model the cache refuses is answered
/// `refused`, with why. A scene's images are asked for, stored and refused the same way, in their own cache, and the
/// answer says the headset draws finishes (decision 843). A scene this build cannot read, as a newer Mac's with a furniture kind it does not know, is
/// refused in words, with its `sendID` when that can be read, and the session goes on (decision 861); any other message
/// it cannot read is passed over. A link that ends leaves `lastComplete` as it was. The server may be stopped and
/// started again. A session listener that fails after it was ready, as on a network change, is started again after
/// `restartDelays`, the last repeated, until it starts or the server stops, and says `listening` when it runs again; a
/// listener whose Bonjour connection died fails at once, so a new one is made (decision 861); a pairing listener that
/// fails ends the code, and a new code starts it again (decision 532).
public actor HeadsetLinkServer {
    /// The waits before each try to start a failed session listener again; the last repeats.
    public static let standardRestartDelays: [Duration] = [
        .seconds(1), .seconds(2), .seconds(5), .seconds(15), .seconds(30),
    ]

    /// Why a scene this build cannot read is refused, as the Mac shows it (decision 861).
    public static let newerBuildWords = "This room needs a newer Drawing Room on the Vision Pro."

    private let identity: ServiceAdvert
    private let sessionListener: any LinkListening
    private let pairingListener: any LinkListening
    private let keys: any LinkKeyStore
    private let cache: ModelCache
    private let imageCache: ModelCache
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
    private let takesChanges: Bool
    private let restartDelays: [Duration]
    /// Whether `start()` ran and `stop()` has not since.
    private var running = false
    /// Starting the session listener again after it failed, at most one.
    private var restartTask: Task<Void, Never>?
    /// The trouble last reported and not yet taken back by `listening`.
    private var reported: ListenerTrouble?
    private var pinned: Set<String> = []
    private var pinnedImages: Set<String> = []
    public private(set) var lastComplete: CompleteScene?
    private let continuation: AsyncStream<HeadsetLinkEvent>.Continuation
    public nonisolated let events: AsyncStream<HeadsetLinkEvent>

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, cache: ModelCache, imageCache: ModelCache, workFolder: URL,
        random: @escaping @Sendable () -> UInt64,
        takesChanges: Bool = false, restartDelays: [Duration] = HeadsetLinkServer.standardRestartDelays
    ) {
        self.takesChanges = takesChanges
        self.restartDelays = restartDelays.isEmpty ? HeadsetLinkServer.standardRestartDelays : restartDelays
        // `random` makes the six-digit codes alone, so tests can seed them; keys come from the system.
        self.identity = identity
        self.sessionListener = sessionListener
        self.pairingListener = pairingListener
        self.keys = keys
        self.cache = cache
        self.imageCache = imageCache
        self.workFolder = workFolder
        generator = ClosureGenerator(source: random)
        (events, continuation) = AsyncStream.makeStream(of: HeadsetLinkEvent.self)
    }

    public var pairingState: PairingGate { gate }

    /// Tells the Mac of a change (decision 2107); throws `.closed` with no Mac connected.
    public func say(_ change: HeadsetChange) async throws(LinkError) {
        guard let session else { throw .closed }
        try await session.channel.send(change.message)
    }

    /// When the connected Mac was last heard from, in the middle of a model too; nil with none connected.
    public func lastHeard() async -> ContinuousClock.Instant? {
        await session?.channel.lastHeard
    }

    /// Models never dropped from the cache besides the shown scene's: the saved last scene's (Task 4.3).
    public func pin(_ digests: Set<String>) async {
        pinned = digests
    }

    /// Images never dropped from the image cache besides the shown scene's: the saved last scene's (decision 843).
    public func pinImages(_ digests: Set<String>) async {
        pinnedImages = digests
    }

    /// Starts the session listener when a Mac is paired and it is not running. Each listener's connections are read
    /// for the server's life, so a stop and a start again work; the app also calls it when it comes back to the
    /// foreground, which starts a listener that failed meanwhile at once.
    public func start() async throws(LinkError) {
        running = true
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
            sayListening()
        } catch {
            report(Self.trouble(error))
            scheduleSessionRestart()
            throw error
        }
    }

    /// Tries to start the session listener again after `restartDelays`, until it runs, the server stops, or no Mac
    /// is paired.
    private func scheduleSessionRestart() {
        guard running, restartTask == nil else { return }
        let delays = restartDelays
        restartTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: delays[min(attempt, delays.count - 1)])
                attempt += 1
                guard let self, await self.restartOnce() else { return }
            }
        }
    }

    /// One try; whether to try again.
    private func restartOnce() async -> Bool {
        guard running, !Task.isCancelled, let record = try? keys.record() else {
            restartTask = nil
            return false
        }
        await lockListeners()
        defer { unlockListeners() }
        guard running, sessionEpoch == nil else {
            restartTask = nil
            return false
        }
        do {
            sessionEpoch = try await sessionListener.start(
                kind: .session, keys: [record.preSharedKey], advert: identity)
            restartTask = nil
            sayListening()
            return false
        } catch {
            // Said again only when the trouble changes, as from a lost service to Local Network access turned off.
            let trouble = Self.trouble(error)
            if trouble != reported { report(trouble) }
            return true
        }
    }

    /// Tells the app a listener failed, and remembers it.
    private func report(_ trouble: ListenerTrouble) {
        reported = trouble
        continuation.yield(.listenerFailed(trouble))
    }

    /// Tells the app the pairing listener failed, which ends the code shown. With the paired Mac's listener running the
    /// headset can still be reached, and nothing tries the pairing listener again, so the trouble is taken back at once.
    private func reportPairing(_ trouble: ListenerTrouble) {
        report(trouble)
        if sessionEpoch != nil { sayListening() }
    }

    /// Takes back the trouble last reported, if any.
    private func sayListening() {
        guard reported != nil else { return }
        reported = nil
        continuation.yield(.listening)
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
            pairingEpoch = try await Self.updateOrStart(
                pairingListener, running: pairingEpoch != nil, kind: .pairing, keys: [code.preSharedKey],
                advert: identity)
        } catch {
            gate.end()
            pairingEpoch = nil
            await pairingListener.stop()
            reportPairing(Self.trouble(error))
            throw error
        }
        // A paired Mac's listener that is still down keeps its line.
        if sessionEpoch != nil || (try? keys.record()) == nil { sayListening() }
        return code
    }

    public func endPairing() async {
        await lockListeners()
        defer { unlockListeners() }
        gate.end()
        pairingTask?.task.cancel()
        await stopPairingListener()
    }

    /// Forgets the paired Mac: its key, its session and the session listener.
    public func unpair() async {
        restartTask?.cancel()
        restartTask = nil
        await lockListeners()
        defer { unlockListeners() }
        try? keys.forget()
        if sessionEpoch != nil {
            sessionEpoch = nil
            await sessionListener.stop()
        }
        reported = nil
        await closeSession()
    }

    /// Stops both listeners and the session; `start()` starts again.
    public func stop() async {
        running = false
        restartTask?.cancel()
        restartTask = nil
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

    /// New keys for a running listener, else a start; a listener that failed is started again (decision 532).
    private static func updateOrStart(
        _ listener: any LinkListening, running: Bool, kind: LinkServiceKind, keys: [PreSharedKey],
        advert: ServiceAdvert
    ) async throws(LinkError) -> UInt64 {
        if running, let epoch = try? await listener.update(keys: keys) { return epoch }
        return try await listener.start(kind: kind, keys: keys, advert: advert)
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
                // A new code offered meanwhile is not locked out by the old one's tries.
                let locked = gate.isLocked && epoch == pairingEpoch
                if locked { await stopPairingListener() }
                unlockListeners()
                if locked { continuation.yield(.pairingLocked) }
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
        case .listenerFailed(let trouble, let epoch):
            // The code can no longer be reached: pairing ends, and a new code starts the listener again.
            guard epoch == pairingEpoch else { return }
            await lockListeners()
            defer { unlockListeners() }
            // A code ended, replaced or used meanwhile has nothing left to fail.
            guard epoch == pairingEpoch else { return }
            gate.end()
            pairingTask?.task.cancel()
            await stopPairingListener()
            reportPairing(trouble)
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
            if let file = answer.file { try? FileManager.default.removeItem(at: file) }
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
            sessionEpoch = try await Self.updateOrStart(
                sessionListener, running: sessionEpoch != nil, kind: .session, keys: [record.preSharedKey],
                advert: identity)
            sayListening()
        } catch {
            sessionEpoch = nil
            report(Self.trouble(error))
            scheduleSessionRestart()
        }
        continuation.yield(.paired(macName: macName))
    }

    static func words(_ error: LinkError) -> String {
        switch error {
        case .transport(let words), .refused(let words), .malformed(let words): words
        case .listenerUnavailable(let trouble): trouble.words
        default: String(describing: error)
        }
    }

    /// Why a listener could not start, sorted (decision 861).
    static func trouble(_ error: LinkError) -> ListenerTrouble {
        ListenerTrouble(error)
    }

    /// A session connection replaces the one before it.
    private func handleSession(_ connection: IncomingConnection) async {
        if case .listenerFailed(let trouble, let epoch) = connection {
            // A failure of a listener since replaced or stopped is not this one's.
            guard epoch == sessionEpoch else { return }
            await lockListeners()
            let current = epoch == sessionEpoch
            if current {
                sessionEpoch = nil
                await sessionListener.stop()
            }
            unlockListeners()
            guard current else { return }
            report(trouble)
            scheduleSessionRestart()
            return
        }
        guard case .accepted(let stream, let epoch) = connection else { return }
        guard epoch == sessionEpoch else {
            await stream.close()
            return
        }
        // The new session is the server's before the old one's close is awaited, so nothing meanwhile sees neither.
        let old = session
        let id = UUID()
        let channel = LinkChannel(stream: stream, workFolder: workFolder)
        let task: Task<Void, Never> = Task { [weak self] in
            await self?.serve(channel, id: id)
        }
        session = ActiveSession(id: id, channel: channel, task: task)
        if let old {
            old.task.cancel()
            await old.channel.close()
        }
        continuation.yield(.connected(macName: (try? keys.record())?.peerName ?? ""))
    }

    private func serve(_ channel: LinkChannel, id: UUID) async {
        var pending: SceneMessage?
        // The pending scene's images dropped, by digest, with why: the scene completes without them.
        var dropped: [String: String] = [:]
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
                dropped = [:]
                let missing = await cache.missing(scene.models.map(\.digest))
                let missingImages = await imageCache.missing(scene.listedImages.map(\.digest))
                let answer = LinkMessage.needModels(digests: missing, images: missingImages)
                guard (try? await channel.send(answer)) != nil else { return }
                if missing.isEmpty && missingImages.isEmpty {
                    pending = nil
                    _ = await complete(scene, on: channel, dropped: dropped)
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
                if await isComplete(scene, dropped: dropped) {
                    pending = nil
                    _ = await complete(scene, on: channel, dropped: dropped)
                }
            case .image(let header, let file):
                guard let scene = pending,
                    scene.listedImages.contains(where: {
                        $0.digest == header.digest && $0.fileExtension == header.fileExtension
                    })
                else {
                    try? FileManager.default.removeItem(at: file)
                    continue
                }
                let shown = lastComplete?.message.listedImages.map(\.digest) ?? []
                let keep = Set(scene.listedImages.map(\.digest)).union(shown).union(pinnedImages)
                if header.byteCount == 0 {
                    // The Mac no longer has it: dropped, and the scene completes without it.
                    try? FileManager.default.removeItem(at: file)
                    dropped[header.digest] = Self.missingImageWords(Self.place(of: header.digest, in: scene))
                } else {
                    do {
                        _ = try await imageCache.store(
                            file, digest: header.digest, fileExtension: header.fileExtension.rawValue, pinned: keep)
                    } catch {
                        // A refused image is dropped, never the scene: its wall is drawn in its color, or not at
                        // all, and its rug as a box, and the headset says which (decision 843, as amended).
                        try? FileManager.default.removeItem(at: file)
                        dropped[header.digest] = Self.imageWords(
                            for: error, place: Self.place(of: header.digest, in: scene))
                    }
                }
                if await isComplete(scene, dropped: dropped) {
                    pending = nil
                    _ = await complete(scene, on: channel, dropped: dropped)
                }
            case .unreadable(let message):
                // A newer Mac's message of a kind this build does not know is passed over; a scene is answered.
                guard message.type == "scene" else { continue }
                pending = nil
                continuation.yield(.sceneUnreadable)
                let refusal = LinkMessage.refused(sendID: message.sendID, reason: Self.newerBuildWords)
                guard (try? await channel.send(refusal)) != nil else { return }
            case .message(.changeState(let state)):
                continuation.yield(.change(.state(state)))
            case .message(.changeTerms(let terms)):
                continuation.yield(.change(.terms(terms)))
            case .message(.pieceThumbs(let thumbs)):
                continuation.yield(.change(.thumbs(thumbs)))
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

    /// Whether every model and every image the scene lists is in its cache.
    private func isComplete(_ scene: SceneMessage, dropped: [String: String]) async -> Bool {
        let models = await cache.missing(scene.models.map(\.digest))
        let images = await imageCache.missing(scene.listedImages.map(\.digest)).filter { dropped[$0] == nil }
        return models.isEmpty && images.isEmpty
    }

    /// Yields the scene with its models' and images' files and answers `shown`, saying it draws finishes; false when
    /// a model has left the cache. An image gone from its cache meanwhile is left out: its wall or rug is drawn
    /// without it (decision 843).
    private func complete(_ scene: SceneMessage, on channel: LinkChannel, dropped: [String: String]) async -> Bool {
        var files: [String: URL] = [:]
        for model in scene.models {
            guard let url = await cache.url(for: model.digest) else {
                try? await channel.send(
                    .refused(sendID: scene.sendID, reason: "A model left the Vision Pro's cache. Send again."))
                return false
            }
            files[model.itemID] = url
        }
        var images: [String: URL] = [:]
        var problems: [String] = []
        for image in scene.listedImages {
            if let words = dropped[image.digest] {
                problems.append(words)
            } else if let url = await imageCache.url(for: image.digest) {
                images[image.fileName] = url
            }
        }
        let complete = CompleteScene(message: scene, modelFiles: files, imageFiles: images, imageProblems: problems)
        lastComplete = complete
        continuation.yield(.scene(complete))
        try? await channel.send(.shown(sendID: scene.sendID, finishes: true, changes: takesChanges))
        return true
    }

    /// Where `digest`'s image shows in `scene`: the proposed walls, rugs and wall art that name it, as "wall-2 and rug-1",
    /// else "an image of the scene".
    static func place(of digest: String, in scene: SceneMessage) -> String {
        let walls = RoomSurfaces.proposedWallFinishes(room: scene.room, layout: scene.layout)
            .filter { $0.finish.image?.digest == digest }.map(\.wallID)
        let rugs = (scene.rugImages ?? []).filter { $0.image.digest == digest }.map(\.itemID)
        let arts = (scene.artImages ?? []).filter { $0.image.digest == digest }.map(\.itemID)
        let places = walls + rugs + arts
        switch places.count {
        case 0: return "an image of the scene"
        case 1: return "the image for \(places[0])"
        default: return "the image for \(places.dropLast().joined(separator: ", ")) and \(places[places.count - 1])"
        }
    }

    /// Why the image cache refused an image, in words for the headset's panel, which name where it shows
    /// (decision 843, as amended).
    static func imageWords(for error: ModelCacheError, place: String) -> String {
        let capitalized = place.prefix(1).uppercased() + place.dropFirst()
        switch error {
        case .tooLarge(let bytes):
            let megabytes = (Double(bytes) / 1_048_576).rounded()
            return
                "\(capitalized) is \(Int(megabytes)) MB, more than the Vision Pro's image cache holds, so it is not shown."
        case .full:
            return "The Vision Pro's image cache is full of images it must keep, so \(place) is not shown."
        case .digestMismatch:
            return "\(capitalized) arrived damaged, so it is not shown. Send again from your Mac."
        case .io(let words):
            return "\(capitalized) could not be kept, so it is not shown: \(words)"
        }
    }

    /// What the headset says of an image the Mac no longer had when asked.
    static func missingImageWords(_ place: String) -> String {
        "\(place.prefix(1).uppercased() + place.dropFirst()) was not on your Mac, so it is not shown."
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
