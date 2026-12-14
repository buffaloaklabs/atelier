import AtelierCore
import DrawingRoomLink
import Foundation
import Observation

/// The headset app's state (decision 528): the link's server, the last complete scene and its pieces, pairing, and the
/// alignment. The app's views read it and RealityKit draws `pieces` at `alignment.outlineTransform`; everything a test
/// can check is here, over the memory network.
@Observable @MainActor
public final class HeadsetModel {
    /// What the window says when nothing is paired.
    public static let unpairedLine = "Not paired with a Mac. Choose Pair with a Mac."
    public static let waitingLine = "Waiting for your Mac"
    /// What the window says when the Mac sent a room this build cannot read (decision 861).
    public static let unreadableSceneLine =
        "Your Mac sent a room this Drawing Room cannot read. Install the newer build on this Vision Pro."
    public static let missingModelsWords = "Some pieces are shown as boxes until your Mac sends again."

    @ObservationIgnored private let server: HeadsetLinkServer
    @ObservationIgnored private let cache: ModelCache
    @ObservationIgnored private let imageCache: ModelCache
    @ObservationIgnored private let keys: any LinkKeyStore
    @ObservationIgnored private let sceneStore: SceneStore
    @ObservationIgnored private let anchors: AnchorMemory
    @ObservationIgnored private var eventsTask: Task<Void, Never>?

    public private(set) var statusLine: String
    /// The code shown while pairing is offered.
    public private(set) var pairingCode: PairingCode?
    public private(set) var pairingLocked = false
    /// The last pairing try that failed, or why pairing could not start.
    public private(set) var pairingMessage: String?
    public private(set) var pairedMacName: String?
    public private(set) var scene: CompleteScene?
    public private(set) var pieces: [PlacedPiece] = []
    public var alignment = AlignmentSession() {
        didSet {
            // Another room's line holds until that room is anchored (decision 533).
            if case .anchored = alignment.phase { anotherRoomLine = nil }
        }
    }
    public private(set) var missingModelsLine: String?
    /// Why the headset cannot listen now; it keeps trying.
    public private(set) var networkLine: String?
    /// Said when a send brings another room than the one shown, until it is aligned.
    public private(set) var anotherRoomLine: String?
    /// Whether a Mac is connected now.
    public private(set) var isConnected = false

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, cacheFolder: URL, imageCacheFolder: URL, supportFolder: URL,
        random: @escaping @Sendable () -> UInt64,
        restartDelays: [Duration] = HeadsetLinkServer.standardRestartDelays
    ) {
        self.keys = keys
        cache = ModelCache(folder: cacheFolder)
        imageCache = ModelCache(folder: imageCacheFolder, capacity: ModelCache.imageCapacity)
        sceneStore = SceneStore(folder: supportFolder)
        anchors = AnchorMemory(folder: supportFolder)
        server = HeadsetLinkServer(
            identity: identity, sessionListener: sessionListener, pairingListener: pairingListener, keys: keys,
            cache: cache, imageCache: imageCache,
            workFolder: FileManager.default.temporaryDirectory.appending(path: "drawing-room-link"),
            random: random, restartDelays: restartDelays)
        let paired = (try? keys.record())?.peerName
        pairedMacName = paired
        statusLine = paired == nil ? HeadsetModel.unpairedLine : HeadsetModel.waitingLine
    }

    /// Shows the saved scene, its models pinned, then starts the link. Called again when the app comes back to the
    /// foreground, it starts a listener that failed meanwhile.
    public func start() async {
        if eventsTask == nil {
            try? FileManager.default.createDirectory(
                at: FileManager.default.temporaryDirectory.appending(path: "drawing-room-link"),
                withIntermediateDirectories: true)
            let events = server.events
            eventsTask = Task { [weak self] in
                for await event in events {
                    await self?.handle(event)
                }
            }
            // A scene the Mac sent meanwhile is newer than the saved one (decision 533).
            if scene == nil, let saved = sceneStore.load() { await show(saved: saved.message) }
        }
        do throws(LinkError) {
            try await server.start()
        } catch {
            networkLine = Self.networkWords(ListenerTrouble(error))
        }
    }

    /// Pair with a Mac: a code, shown until a Mac pairs, the code is ended, or five wrong tries lock it.
    public func pairWithAMac() async {
        do {
            let code = try await server.offerPairing()
            pairingCode = code
            pairingLocked = false
            pairingMessage = nil
        } catch {
            pairingCode = nil
            pairingMessage =
                "Pairing could not start (\(String(describing: error))). If Drawing Room asked for Local Network "
                + "access, allow it, then choose Pair with a Mac again."
        }
    }

    /// New Code, after a lockout.
    public func newCode() async {
        await pairWithAMac()
    }

    /// Cancel: the code is no longer offered.
    public func endPairing() async {
        await server.endPairing()
        pairingCode = nil
        pairingMessage = nil
    }

    /// Forgets the paired Mac.
    public func unpair() async {
        await server.unpair()
        pairedMacName = nil
        isConnected = false
        statusLine = Self.unpairedLine
    }

    /// The room is accepted at the world anchor `anchorID`: remembered for the scene's room.
    public func anchorAccepted(_ anchorID: UUID) throws {
        guard let roomID = scene?.message.room.id else { return }
        try anchors.remember(AnchorRecord(anchorID: anchorID, savedAt: Date()), forRoom: roomID)
    }

    /// The anchor remembered for the scene's room.
    public var rememberedAnchorID: UUID? {
        scene.flatMap { anchors.anchor(forRoom: $0.message.room.id)?.anchorID }
    }

    /// The line naming an invalid layout, when the scene's is.
    public var invalidLine: String? {
        scene?.message.invalidSummary.map(AlignmentText.invalidLine)
    }

    private func handle(_ event: HeadsetLinkEvent) async {
        switch event {
        case .paired(let macName):
            pairedMacName = macName
            pairingCode = nil
            pairingLocked = false
            pairingMessage = nil
            statusLine = Self.waitingLine
        case .pairingFailed(let triesLeft):
            pairingMessage = "That code did not match. \(triesLeft) \(triesLeft == 1 ? "try" : "tries") left."
        case .pairingLocked:
            pairingCode = nil
            pairingLocked = true
            pairingMessage = "Too many wrong codes. Choose New Code to try again."
        case .listenerFailed(let trouble):
            networkLine = Self.networkWords(trouble)
            if await !server.pairingState.isOffered, pairingCode != nil {
                pairingCode = nil
                pairingMessage = "Pairing stopped when the network changed. Choose Pair with a Mac again."
            }
        case .listening:
            networkLine = nil
        case .connected(let macName):
            networkLine = nil
            isConnected = true
            statusLine = "Connected to \(macName)"
        case .disconnected, .stopped:
            isConnected = false
            statusLine = pairedMacName == nil ? Self.unpairedLine : Self.waitingLine
        case .sceneUnreadable:
            statusLine = Self.unreadableSceneLine
        case .scene(let complete):
            try? sceneStore.save(complete.message)
            apply(complete)
            var line = "Received \(complete.message.layoutName)."
            if let invalidLine { line += " " + invalidLine }
            statusLine = line
            await server.pin(Set(complete.message.models.map(\.digest)))
        }
    }

    /// Shows the scene saved by an earlier launch, its pieces whose models are gone drawn as boxes.
    private func show(saved message: SceneMessage) async {
        var files: [String: URL] = [:]
        for model in message.models {
            if let url = await cache.url(for: model.digest) { files[model.itemID] = url }
        }
        guard scene == nil else { return }
        apply(CompleteScene(message: message, modelFiles: files))
        missingModelsLine = files.count < message.models.count ? Self.missingModelsWords : nil
        statusLine = "Showing \(message.layoutName)" + (invalidLine.map { ". " + $0 } ?? ".")
        await server.pin(Set(message.models.map(\.digest)))
    }

    /// Everything a scene changes on screen, at once, so no view sees half of it; the caller pins its models after.
    private func apply(_ complete: CompleteScene) {
        let previousRoomID = scene?.message.room.id
        scene = complete
        pieces = ScenePlacement.pieces(of: complete.message, modelFiles: complete.modelFiles)
        missingModelsLine = nil
        let room = complete.message.room
        // The same room keeps the alignment's step; another aligns again, or waits for its remembered anchor.
        let job = alignment.received(room, rememberedAnchor: anchors.anchor(forRoom: room.id) != nil)
        if let previousRoomID, previousRoomID != room.id, alignment.phase != .waitingForAnchor {
            anotherRoomLine = AlignmentText.anotherRoom(room.name)
        } else if previousRoomID != room.id {
            anotherRoomLine = nil
        }
        runFit(job)
    }

    /// The walls the headset sees now, fitted off the main actor (decision 533).
    public func wallsDetected(_ walls: [DetectedWall]) {
        runFit(alignment.record(walls))
    }

    /// Align Again: the automatic fit from the start, over the walls already seen (decision 533).
    public func realign() {
        runFit(alignment.realign())
    }

    /// Runs `job`'s fit in a detached task and applies its result here, where `apply` drops it if anything changed
    /// meanwhile.
    private func runFit(_ job: AlignmentSession.FitJob?) {
        guard let job else { return }
        Task {
            let fit = await Task.detached(priority: .userInitiated) { job.run() }.value
            alignment.apply(fit, version: job.version)
        }
    }

    /// Why the headset cannot listen, in words for the window (decision 861): a lost Bonjour service is not a
    /// question of Local Network access, so only the other troubles name it.
    static func networkWords(_ trouble: ListenerTrouble) -> String {
        switch trouble {
        case .serviceLost:
            "Drawing Room lost its connection to the network service; it is starting again. If this stays, quit and "
                + "reopen Drawing Room."
        case .localNetworkDenied:
            "Drawing Room cannot listen on this network: Local Network access is off for it. Turn it on for Drawing "
                + "Room in Settings; it keeps trying."
        case .other(let words):
            "Drawing Room cannot listen on this network now (\(words)). It keeps trying; check that Local Network "
                + "access is on for Drawing Room in Settings."
        }
    }
}
