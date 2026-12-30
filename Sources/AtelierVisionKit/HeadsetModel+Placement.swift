import AtelierCore
import DrawingRoomLink
import Foundation

/// The placement mode over the scene and the room's anchor (decision 1303): the app calls these for its buttons and
/// its hand tracking, and draws the ghosts and the guidance they give.
extension HeadsetModel {
    /// The room is anchored, its anchor's place and floor height are known, and the scene has a placeable item.
    public var canPlacePieces: Bool {
        guard case .anchored = alignment.phase, changing == nil, anchorTransform != nil, anchorFloorHeight != nil
        else { return false }
        return scene?.message.layout.items.contains(where: PlacementTargets.isPlaceable) ?? false
    }

    /// Starts the mode over the scene's layout and what was recorded for it; ignored while placing or unless
    /// `canPlacePieces`.
    public func startPlacing() {
        guard placement == nil, canPlacePieces else { return }
        // The records are held against ghosts that ride the walls seen, so those come first.
        snapWalls()
        placementProblem = nil
        makePlacement()
    }

    /// Ends the mode; what was placed stays recorded, and records a save lost are tried once more.
    public func stopPlacing() {
        guard placement != nil else { return }
        retrySaving()
        placement = nil
        placementLayoutID = nil
        placementAnchorID = nil
        placementIsUnsaved = false
    }

    /// Whether the room stands on its anchor in `phase`, its tracking lost for now or not: the mode goes on only then.
    static func standsOnAnchor(_ phase: AlignmentSession.Phase) -> Bool {
        switch phase {
        case .anchored, .trackingLost: true
        default: false
        }
    }

    // MARK: What the app draws

    /// Every piece's ghost, in the room's frame; none when not placing.
    public var placementGhosts: [PlacementGhost] {
        placement?.ghosts(
            modelFiles: scene?.modelFiles ?? [:], seatHeights: scene?.message.seatHeightsByItem ?? [:]) ?? []
    }

    /// The pieces the viewer keeps drawing while placing: none in phase 1.
    public var piecesShownWhilePlacing: [PlacedPiece] { [] }

    /// The active piece's guidance; `facingWorld` is where the owner faces on the world's floor.
    public func placementGuidance(facingWorld: Vec2?, now: Date = Date()) -> PlacementGuidance? {
        placement.flatMap { PlacementGuidance.make($0, facing: facingWorld.flatMap(roomFacing), now: now) }
    }

    /// A direction on the world's floor in the room's frame; nil until the anchor's place is known.
    private func roomFacing(_ facing: Vec2) -> Vec2? {
        guard let inverse = anchorTransform?.inverse else { return nil }
        return inverse.apply(facing) - inverse.apply(.zero)
    }

    // MARK: The owner's actions

    public func placementActivate(_ itemID: String) {
        changePlacement { $0.activate(itemID) }
    }

    public func placementSetRound(_ round: Bool) {
        changePlacement { $0.setRound(round) }
    }

    /// Starts taking pinches; one already held does not count.
    public func placementMeasure() {
        changePlacement { $0.measure() }
        if placement?.isMeasuring == true { touch.arm() }
    }

    public func placementCancelMeasuring() {
        changePlacement { $0.cancelMeasuring() }
    }

    public func placementConfirm(at time: Date = Date()) {
        changePlacement(at: time) { $0.confirm(at: time) }
    }

    public func placementSkip(at time: Date = Date()) {
        changePlacement(at: time) { $0.skip(at: time) }
    }

    public func placementUnplace(_ itemID: String) {
        changePlacement { $0.unplace(itemID) }
    }

    /// One sample of a hand in the world, from the app's hand tracking, at `time` on its clock. Ignored unless
    /// measuring in a room whose anchor is tracked; a held pinch reaches the session in the room's frame.
    public func handSample(
        hand: TouchRegistration.Hand, thumbTip: SIMD3<Double>, indexTip: SIMD3<Double>, at time: TimeInterval,
        now: Date = Date()
    ) {
        guard placement?.isMeasuring == true, case .anchored = alignment.phase,
            let inverse = anchorTransform?.inverse, let floorHeight = anchorFloorHeight
        else { return }
        func inRoom(_ world: SIMD3<Double>) -> SIMD3<Double> {
            let plan = inverse.apply(Vec2(x: world.x, z: world.z))
            return SIMD3(plan.x, world.y - floorHeight, plan.z)
        }
        guard let point = touch.sample(hand: hand, thumbTip: inRoom(thumbTip), indexTip: inRoom(indexTip), at: time)
        else { return }
        changePlacement { $0.pinched(point, at: now) }
    }

    // MARK: The session

    /// The scene or the walls seen changed. An edit of the layout being placed updates the session; another layout of
    /// the same room starts one of its own, from its own records, since the pieces placed for one say nothing of the
    /// other even where they share an ID.
    func updatePlacement() {
        guard placement != nil, let message = scene?.message else { return }
        guard message.layout.id == placementLayoutID else {
            // The scene is another layout's now, but of the same room, so the records still go under their own key.
            retrySaving()
            makePlacement()
            return
        }
        changePlacement { $0.update(layout: message.layout, room: message.room, snaps: snaps) }
    }

    /// A session for the scene's layout from its saved records. A record it sends back stays in the file until the
    /// next change is saved, so a mode started and left alone loses nothing. Records measured under another anchor than
    /// the room's own now are in a frame that has moved (decision 1301).
    private func makePlacement() {
        guard let message = scene?.message else { return }
        placementLayoutID = message.layout.id
        placementIsUnsaved = false
        let current = rememberedAnchorID
        let stored = placementMemory.anchorID(forRoom: message.room.id, layout: message.layout.id)
        placementAnchorID = current ?? stored
        placement = PlacementSession(
            layout: message.layout, room: message.room, snaps: snaps,
            records: placementMemory.records(forRoom: message.room.id, layout: message.layout.id),
            alignedAgain: current != nil && stored != nil && current != stored)
    }

    /// Applies `change`, and saves the records when it changed them.
    private func changePlacement(at time: Date = Date(), _ change: (inout PlacementSession) -> Void) {
        guard let earlier = placement else { return }
        var session = earlier
        change(&session)
        // The walls seen come twice a second; views redraw only for a session that changed.
        guard session != earlier else { return }
        placement = session
        if session.records != earlier.records { savePlacement(at: time) }
    }

    /// Before the session goes: its records, if the last save of them failed.
    private func retrySaving() {
        if placementIsUnsaved { savePlacement(at: Date()) }
    }

    /// Saves all of the session's records. A save that fails says so and the mode goes on; the next change saves them
    /// all again.
    private func savePlacement(at time: Date) {
        guard let placement, let roomID = scene?.message.room.id, let layoutID = placementLayoutID else { return }
        do {
            let records = placement.records.values.sorted { $0.itemID < $1.itemID }
            try placementMemory.save(
                records, forRoom: roomID, layout: layoutID, at: time, anchorID: placementAnchorID)
            placementIsUnsaved = false
            placementProblem = nil
        } catch {
            placementIsUnsaved = true
            placementProblem = PlacementText.notSaved
        }
    }
}
