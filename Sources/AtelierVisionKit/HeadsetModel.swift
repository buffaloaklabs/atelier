import AtelierCore
import DrawingRoomLink
import Foundation
import Observation

/// The headset app's state (decision 528): the link's server, the last complete scene and its pieces, pairing, and the
/// alignment. The app's views read it and RealityKit draws `pieces` at `alignment.outlineTransform`; everything a test
/// can check is here, over the memory network. It also holds the scene's paint (decision 845): what is painted, where
/// each painted wall's panel stands on the real wall the headset sees, the Finishes switch and the paint depth.
/// The placement mode (decision 1303) is in `HeadsetModel+Placement.swift`; only its state is kept here.
@Observable @MainActor
public final class HeadsetModel {
    /// What the window says when nothing is paired.
    public static let unpairedLine = "Not paired with a Mac. Choose Pair with a Mac."
    public static let waitingLine = "Waiting for your Mac"
    /// What the window says when the Mac sent a room this build cannot read (decision 861).
    public static let unreadableSceneLine =
        "Your Mac sent a room this Drawing Room cannot read. Install the newer build on this Vision Pro."
    public static let missingModelsWords = "Some pieces are shown as boxes until your Mac sends again."

    @ObservationIgnored let server: HeadsetLinkServer
    @ObservationIgnored private let cache: ModelCache
    @ObservationIgnored private let imageCache: ModelCache
    @ObservationIgnored private let keys: any LinkKeyStore
    @ObservationIgnored private let sceneStore: SceneStore
    @ObservationIgnored private let anchors: AnchorMemory
    @ObservationIgnored private let supportFolder: URL
    /// What the scene paints, whatever the switch says.
    @ObservationIgnored private var scenePaint = ScenePaint.none
    /// Each wall slid onto the real wall seen, for the scene's room.
    @ObservationIgnored private(set) var snaps: [SnappedWall] = []
    /// The room's anchor's place in the world, once tracked (decision 845). Observed, with its floor height, since
    /// `canPlacePieces` turns on them.
    private(set) var anchorTransform: AlignmentTransform?
    /// The anchor's height in the world, where the room's floor is (decision 1303).
    private(set) var anchorFloorHeight: Double?
    /// The layout `placement` was made from, so another layout of the same room is told from an edit.
    @ObservationIgnored var placementLayoutID: String?
    /// The room's anchor `placement` began under, which its records are saved with: the room may have another by the
    /// time a save is tried again.
    @ObservationIgnored var placementAnchorID: UUID?
    /// Whether the last save of `placement`'s records failed.
    @ObservationIgnored var placementIsUnsaved = false
    @ObservationIgnored let placementMemory: PlacementMemory
    /// Reads the held pinches while measuring.
    @ObservationIgnored var touch = TouchRegistration()
    /// Why each image the headset dropped from the scene is not shown (decision 843, as amended).
    @ObservationIgnored private var imageProblems: [String] = []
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
            // Before the paint, which would move the ghosts of a mode that is over.
            if !Self.standsOnAnchor(alignment.phase) {
                stopPlacing()
                stopChanging()
            }
            if alignment.outlineTransform != oldValue.outlineTransform
                || alignment.detectedWalls != oldValue.detectedWalls || alignment.phase != oldValue.phase
            {
                placePaint()
            }
        }
    }
    /// What is painted now: `.none` while the Finishes switch is off (decision 845).
    public private(set) var paint = ScenePaint.none
    /// Whether the scene proposes anything to paint: the switch shows when true, whatever its state.
    public private(set) var hasProposals = false
    public private(set) var showsFinishes: Bool
    /// How far in front of the real wall the paint stands, in meters.
    public private(set) var paintDepth: Double
    /// Where each painted wall's paint stands, in the room's frame.
    public private(set) var panels: [WallPanel] = []
    /// The paint in words: the summary, each painted wall with no real wall found near it, then any missing image.
    public private(set) var paintLines: [String] = []
    public private(set) var missingModelsLine: String?
    /// Why the headset cannot listen now; it keeps trying.
    public private(set) var networkLine: String?
    /// Said when a send brings another room than the one shown, until it is aligned.
    public private(set) var anotherRoomLine: String?
    /// The placement mode, while the owner places the real pieces (decision 1303).
    public internal(set) var placement: PlacementSession?
    /// Why placements were not saved, for the panel; nil once a save succeeds or the mode starts. It outlasts the mode,
    /// or the layout, whose records were lost.
    public internal(set) var placementProblem: String?
    /// Change Pieces, while the owner asks for changes (decision 2115).
    public internal(set) var changing: PieceChanging?
    /// The pieces a change not kept takes away, drawn faint.
    public internal(set) var fadedPieces: [PlacedPiece] = []
    /// Where the chosen piece's card is, in the room's frame.
    public internal(set) var changeCardPoint: SIMD3<Double>?
    @ObservationIgnored var changingLayoutID: String?
    /// The connection dropped while changing, so the Mac is asked where the changes stand once it is back.
    @ObservationIgnored var changesNeedSaying = false
    /// What is said goes in order.
    @ObservationIgnored private var saying: Task<Void, Never>?
    /// Whether a Mac is connected now.
    public private(set) var isConnected = false

    public init(
        identity: ServiceAdvert, sessionListener: any LinkListening, pairingListener: any LinkListening,
        keys: any LinkKeyStore, cacheFolder: URL, imageCacheFolder: URL, supportFolder: URL,
        random: @escaping @Sendable () -> UInt64,
        restartDelays: [Duration] = HeadsetLinkServer.standardRestartDelays
    ) {
        self.keys = keys
        self.supportFolder = supportFolder
        let settings = PaintSettings.load(from: supportFolder)
        showsFinishes = settings.showsFinishes
        paintDepth = settings.paintDepth
        cache = ModelCache(folder: cacheFolder)
        imageCache = ModelCache(folder: imageCacheFolder, capacity: ModelCache.imageCapacity)
        sceneStore = SceneStore(folder: supportFolder)
        anchors = AnchorMemory(folder: supportFolder)
        placementMemory = PlacementMemory(folder: supportFolder)
        server = HeadsetLinkServer(
            identity: identity, sessionListener: sessionListener, pairingListener: pairingListener, keys: keys,
            cache: cache, imageCache: imageCache,
            workFolder: FileManager.default.temporaryDirectory.appending(path: "drawing-room-link"),
            random: random, takesChanges: true, restartDelays: restartDelays)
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
        // Nothing listens now, so nothing fails to.
        networkLine = nil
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
            changeDisconnected()
            statusLine = pairedMacName == nil ? Self.unpairedLine : Self.waitingLine
        case .sceneUnreadable:
            statusLine = Self.unreadableSceneLine
        case .change(let said): changeReceived(said)
        case .scene(let complete):
            // A product not kept never comes back as the real layout (decision 2115).
            if complete.message.proposed == nil { try? sceneStore.save(complete.message) }
            apply(complete)
            var line = "Received \(complete.message.layoutName)."
            if let invalidLine { line += " " + invalidLine }
            statusLine = line
            await server.pin(Set(complete.message.models.map(\.digest)))
            await server.pinImages(Set(complete.message.listedImages.map(\.digest)))
        }
    }

    /// Shows the scene saved by an earlier launch, its pieces whose models are gone drawn as boxes and its walls and
    /// rugs whose images are gone drawn without them (decision 845).
    private func show(saved message: SceneMessage) async {
        var files: [String: URL] = [:]
        for model in message.models {
            if let url = await cache.url(for: model.digest) { files[model.itemID] = url }
        }
        var images: [String: URL] = [:]
        for image in message.listedImages {
            if let url = await imageCache.url(for: image.digest) { images[image.fileName] = url }
        }
        guard scene == nil else { return }
        apply(CompleteScene(message: message, modelFiles: files, imageFiles: images))
        missingModelsLine = files.count < message.models.count ? Self.missingModelsWords : nil
        statusLine = "Showing \(message.layoutName)" + (invalidLine.map { ". " + $0 } ?? ".")
        await server.pin(Set(message.models.map(\.digest)))
        await server.pinImages(Set(message.listedImages.map(\.digest)))
    }

    /// Everything a scene changes on screen, at once, so no view sees half of it; the caller pins its models after.
    private func apply(_ complete: CompleteScene) {
        let previousRoomID = scene?.message.room.id
        let previousPieces = pieces
        if previousRoomID != complete.message.room.id {
            stopPlacing()
            stopChanging()
        }
        scene = complete
        missingModelsLine = nil
        scenePaint = ScenePaint.make(scene: complete.message, imageFiles: complete.imageFiles)
        imageProblems = complete.imageProblems
        if previousRoomID != complete.message.room.id {
            snaps = []
            anchorTransform = nil
            anchorFloorHeight = nil
        }
        let room = complete.message.room
        // The same room keeps the alignment's step; another aligns again, or waits for its remembered anchor.
        let job = alignment.received(room, rememberedAnchor: anchors.anchor(forRoom: room.id) != nil)
        if let previousRoomID, previousRoomID != room.id, alignment.phase != .waitingForAnchor {
            anotherRoomLine = AlignmentText.anotherRoom(room.name)
        } else if previousRoomID != room.id {
            anotherRoomLine = nil
        }
        runFit(job)
        placePaint()
        updateChanging(previous: previousPieces)
    }

    /// Tells the Mac of a change. One that cannot be sent is told again by nothing: the connection has dropped, which
    /// the owner sees.
    func say(_ change: HeadsetChange) {
        let before = saying
        let server = server
        saying = Task {
            await before?.value
            try? await server.say(change)
        }
    }

    /// A place on the world's floor in the room's frame; nil until the anchor's place is known.
    func roomPoint(_ world: Vec2) -> Vec2? { anchorTransform?.inverse.apply(world) }

    /// The Finishes switch: off, nothing is painted; remembered across launches (decision 845).
    public func setShowsFinishes(_ on: Bool) {
        guard on != showsFinishes else { return }
        showsFinishes = on
        saveSettings()
        placePaint()
    }

    /// Paint depth − and +: `steps` centimeters, within `ScenePaint.paintDepthRange`; remembered across launches.
    public func stepPaintDepth(by steps: Int) {
        let depth = PaintSettings.clamped(paintDepth + Double(steps) * ScenePaint.paintDepthStep)
        guard depth != paintDepth else { return }
        paintDepth = depth
        saveSettings()
        placePaint()
    }

    /// Where the room's remembered anchor is in the world and its floor's height there, nil while it is not tracked, so
    /// the paint and the placement ghosts are snapped to the walls seen while the room stands on its anchor (decision
    /// 845) and a pinch in the world is put in the room's frame (decision 1303). The app reports a place before it
    /// tells the alignment that the anchor is tracked.
    public func roomAnchorPlaced(_ transform: AlignmentTransform?, floorHeight: Double?) {
        if floorHeight != anchorFloorHeight { anchorFloorHeight = floorHeight }
        guard transform != anchorTransform else { return }
        anchorTransform = transform
        placePaint()
    }

    /// The room's immersive space closed (decision 1626). The next one's origin is wherever the owner then stands, so no
    /// place in the world outlasts it: an anchored room is lost until its anchor is found again, and one not anchored
    /// yet is fitted from the start.
    public func roomClosed() {
        roomAnchorPlaced(nil, floorHeight: nil)
        alignment.closed(hasAnchor: rememberedAnchorID != nil)
    }

    private func saveSettings() {
        try? PaintSettings(showsFinishes: showsFinishes, paintDepth: paintDepth).save(to: supportFolder)
    }

    /// The room's place in the world the paint is snapped under: the anchor's while the room stands on it, else where
    /// the alignment shows it; nil when neither is known.
    private var paintTransform: AlignmentTransform? {
        switch alignment.phase {
        case .anchored, .trackingLost: anchorTransform
        default: alignment.outlineTransform
        }
    }

    /// Slides the scene's walls onto the walls seen. While placing, a lost room keeps the slides it has, whatever place
    /// was last reported for its anchor, so losing it moves no ghost and changes no grade or record (decision 1303). A
    /// room on its anchor whose place is not known keeps them too, painting or placing, so the paint is not drawn on
    /// the plan's lines for a moment when the anchor comes back.
    func snapWalls() {
        guard let room = scene?.message.room else { return }
        if placement != nil, case .trackingLost = alignment.phase { return }
        if let transform = paintTransform {
            snaps = WallSnap.snap(
                room: room, transform: transform, detected: alignment.detectedWalls, previous: snaps)
        } else if !Self.standsOnAnchor(alignment.phase) {
            snaps = []
        }
    }

    /// The paint, its panels on the walls seen and its words, from the scene, the switch, the depth, the alignment and
    /// the walls detected; the pieces, whose rugs lie over the painted ones; and the placement mode's ghosts, which ride
    /// the same walls.
    private func placePaint() {
        hasProposals = scenePaint.hasProposals
        paint = showsFinishes ? scenePaint : .none
        if let scene {
            let placed = ScenePlacement.pieces(
                of: scene.message, modelFiles: scene.modelFiles, imageFiles: scene.imageFiles,
                paintedRugs: Set(paint.rugs.map(\.itemID)))
            if placed != pieces { pieces = placed }
        }
        if placement != nil || !paint.walls.isEmpty { snapWalls() }
        updatePlacement()
        guard let room = scene?.message.room, !paint.walls.isEmpty else {
            panels = []
            paintLines = paintWords(unsnapped: [])
            return
        }
        let painted = Set(paint.walls.map(\.wallID))
        let placed = WallSnap.panels(snaps, room: room, depth: paintDepth).filter { painted.contains($0.wallID) }
        if placed != panels { panels = placed }
        // Before the room is placed, no wall can be looked for, so none is named.
        let unsnapped = paintTransform == nil ? [] : placed.filter { !$0.snapped }.map(\.wallID)
        paintLines = paintWords(unsnapped: unsnapped)
    }

    private func paintWords(unsnapped: [String]) -> [String] {
        guard showsFinishes, scenePaint.hasProposals else { return [] }
        var lines: [String] = []
        if let summary = PaintText.summary(walls: paint.walls.count, rugs: paint.rugs.count) { lines.append(summary) }
        lines += unsnapped.map(PaintText.notFound)
        // An image dropped says why; only an image missing for another reason waits for the Mac.
        if !imageProblems.isEmpty {
            lines += imageProblems
        } else if scenePaint.isMissingImages {
            lines.append(PaintText.missing)
        }
        return lines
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
