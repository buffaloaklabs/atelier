import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import SwiftUI
import simd

/// The room in the real one (decision 528): a root entity in the room's frame, placed where the alignment puts it or
/// at the room's tracked world anchor, holding the outline, the pieces and the paint (decision 847), and while the
/// owner places the real pieces, their ghosts, the guidance and its card (decision 1304); the alignment's or the
/// placement's panel, which has a handle and comes along with the owner (decision 2106); and a pinch on the real room's mesh, which the two-corner alignment reads, or on
/// a ghost, which makes its piece the active one.
struct RoomImmersiveView: View {
    static let spaceID = "room"
    /// Where the panel opens: in front of where the owner stood when the room opened.
    private static let panelStart = SIMD3<Double>(0, 1.2, -0.8)
    /// How often the panel looks where the owner is, and how long it takes to come to them.
    private static let panelInterval: Duration = .milliseconds(100)
    private static let panelMoveTime: TimeInterval = 0.4

    let model: HeadsetModel
    let tracking: RoomTracking
    let pieceTracking: PieceTracking
    let speech: SpeechReader
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var root = Entity()
    @State private var outline = Entity()
    @State private var pieces = Entity()
    @State private var paint = Entity()
    @State private var ghosts = Entity()
    @State private var guidance = Entity()
    /// The edges of the pieces chosen in Change Pieces, and its spinners.
    @State private var changeMarks = Entity()
    @State private var spinners = Entity()
    /// How large each piece's card is drawn, so that it reads from where the owner stands.
    @State private var cardScale: Float = 1
    @State private var changeCardScale: Float = 1
    /// Holds the panel and its handle, at `panelFollowing.position`.
    @State private var panelRoot = Entity()
    @State private var panelHandle = PanelHandle.make()
    @State private var panelFollowing = PanelFollowing(position: Self.panelStart)
    @GestureState private var isDraggingPanel = false
    /// Where the panel was when the drag under way began.
    @State private var panelDragStart: SIMD3<Double>?
    @State private var textures = TextureStore()
    /// Wall art's pictures, apart from the paint's, which lets go of any it does not draw.
    @State private var pictures = TextureStore()
    @State private var pieceModels = PieceModelStore()
    @State private var ghostModels = GhostModelStore()

    /// What the paint is built from: rebuilt when any of it changes.
    private struct PaintState: Equatable {
        var sendID: UUID?
        var paint: ScenePaint
        var panels: [WallPanel]
    }

    /// What the pieces are built from: the scene, the pieces of it to draw, and the rugs whose image the paint draws in
    /// place of their box.
    private struct PiecesState: Equatable {
        var sendID: UUID?
        var pieces: [PlacedPiece]
        var paintedRugs: Set<String>
        /// Change Pieces' (decision 2115): what may be chosen, by name, what is being worked on, and what a change not
        /// kept takes away.
        var choosable: [String: String] = [:]
        var muted: Set<String> = []
        var faded: [PlacedPiece] = []
    }

    var body: some View {
        RealityView { content, attachments in
            root.addChild(outline)
            root.addChild(pieces)
            root.addChild(paint)
            root.addChild(ghosts)
            root.addChild(guidance)
            root.addChild(changeMarks)
            root.addChild(spinners)
            content.add(root)
            content.add(tracking.meshRoot)
            if let panel = attachments.entity(for: "panel") {
                panelRoot.addChild(panel)
                PanelHandle.place(panelHandle, under: panel)
            }
            panelRoot.addChild(panelHandle)
            panelRoot.position = SIMD3<Float>(panelFollowing.position)
            content.add(panelRoot)
            placeCard(attachments.entity(for: "card"))
            placeChangeCard(attachments.entity(for: "change-card"))
        } update: { _, attachments in
            place()
            if let panel = attachments.entity(for: "panel") {
                // The attachment may not have been ready when the room was made.
                if panel.parent == nil { panelRoot.addChild(panel) }
                PanelHandle.place(panelHandle, under: panel)
            }
            placeCard(attachments.entity(for: "card"))
            placeChangeCard(attachments.entity(for: "change-card"))
            placeSpinners { attachments.entity(for: $0) }
        } attachments: {
            Attachment(id: "panel") {
                if isPlacing {
                    PlacementPanel(model: model, tracking: tracking, pieceTracking: pieceTracking)
                } else if isChanging {
                    ChangePanel(model: model, tracking: tracking, speech: speech)
                } else {
                    AlignmentPanel(model: model, tracking: tracking)
                }
            }
            Attachment(id: "card") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let guidance = model.placementGuidance(facingWorld: tracking.facing(), now: context.date) {
                        PlacementCard(model: model, guidance: guidance)
                    }
                }
            }
            Attachment(id: "change-card") { ChangeCard(model: model, speech: speech) }
            ForEach(spinning, id: \.self) { itemID in
                Attachment(id: ChangeEntities.spinnerPrefix + itemID) {
                    Group {
                        if reduceMotion {
                            Image(systemName: "hourglass").font(.title)
                        } else {
                            ProgressView().controlSize(.large)
                        }
                    }
                    .padding(10)
                    .glassBackgroundEffect(in: .circle)
                    .accessibilityLabel("Working on this piece")
                }
            }
        }
        .gesture(
            SpatialTapGesture().targetedToAnyEntity().onEnded { value in
                if value.entity.name.hasPrefix(GhostEntities.namePrefix) {
                    model.placementActivate(String(value.entity.name.dropFirst(GhostEntities.namePrefix.count)))
                    return
                }
                if value.entity.name.hasPrefix(ChangeEntities.namePrefix) {
                    let head = tracking.head()?.position
                    model.changeSelect(
                        String(value.entity.name.dropFirst(ChangeEntities.namePrefix.count)),
                        owner: head.map { Vec2(x: $0.x, z: $0.z) })
                    return
                }
                guard value.entity.name == RoomTracking.meshName else { return }
                let point = value.convert(value.location3D, from: .local, to: .scene)
                model.alignment.pinched(Vec2(x: Double(point.x), z: Double(point.z)))
            },
            // The pinch that measures a corner is no tap: let go once the reading is made, it would choose whichever
            // ghost the owner was looking at.
            isEnabled: model.placement?.isMeasuring != true
        )
        .gesture(
            DragGesture(minimumDistance: 0).targetedToEntity(panelHandle)
                .onChanged { value in
                    let from = value.convert(value.startLocation3D, from: .local, to: .scene)
                    let to = value.convert(value.location3D, from: .local, to: .scene)
                    dragPanel(by: SIMD3<Double>(to - from))
                }
                // A drag the system cuts off lets go too, which `onEnded` would not hear.
                .updating($isDraggingPanel) { _, isDragging, _ in isDragging = true }
        )
        .onChange(of: isDraggingPanel) { _, isDragging in
            if !isDragging { dropPanel() }
        }
        .task { await tracking.run(model: model) }
        .task { await followOwner() }
        .task(id: piecesState) { await rebuild() }
        .task(id: PaintState(sendID: model.scene?.message.sendID, paint: model.paint, panels: model.panels)) {
            await rebuildPaint()
        }
        .task(id: model.rememberedAnchorID) { tracking.syncAnchor(model: model) }
        .task(id: model.placementGhosts) { rebuildGhosts() }
        .task(id: ghostModelKey) { await loadGhostModel() }
        .task(id: drawnGuidance) { rebuildGuidance() }
        .task(id: isPlacing) {
            // `run` returns once reading has started, and only `stop` ends it.
            if isPlacing {
                await pieceTracking.run(model: model)
            } else {
                pieceTracking.stop()
                ghostModels.removeAll()
            }
        }
        .task(id: chosenPieces) {
            changeMarks.children.removeAll()
            changeMarks.addChild(ChangeEntities.edges(of: chosenPieces))
        }
        .task(id: isChanging) {
            guard isChanging else { return }
            await speech.prepare()
        }
        .task(id: isChanging) {
            while isChanging, !Task.isCancelled {
                await model.changeWatch()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        .onChange(of: model.changing?.voice) { _, voice in
            speech.stop()
            switch voice {
            case .listening:
                speech.listen(
                    began: { [model] in model.changeListeningBegan() }, hear: { [model] in model.changeHeard($0) })
            case .typing: openWindow(id: ChangeTypingWindow.windowID)
            case .off, nil: break
            }
        }
        .onChange(of: pieceTracking.problem) { _, problem in
            // No pinch will come to finish the measuring.
            if problem != nil { model.placementCancelMeasuring() }
        }
        .onChange(of: scenePhase) { _, phase in
            // The owner may be back from allowing hand tracking in Settings.
            guard phase == .active else { return }
            Task { if isPlacing { await pieceTracking.run(model: model) } }
        }
        .onAppear { tracking.isOpen = true }
        .onDisappear {
            tracking.stop()
            speech.stop()
            model.roomClosed()
            pieceTracking.stop()
            tracking.isOpen = false
        }
    }

    /// Where the root is, what shows, and how translucent the pieces are.
    private func place() {
        // The two-corner alignment alone reads the real room's mesh. At any other time a real piece or wall in front
        // would take the pinch meant for a ghost or for the panel's handle.
        if case .corners = model.alignment.phase {
            tracking.meshRoot.isEnabled = !isPlacing
        } else {
            tracking.meshRoot.isEnabled = false
        }
        guard let matrix = rootMatrix() else {
            root.isEnabled = false
            return
        }
        root.isEnabled = true
        root.transform = Transform(matrix: matrix)
        // The placement panel asks the owner to check the outline against the walls.
        outline.isEnabled = model.alignment.showsOutline || (isPlacing && model.alignment.showsPieces)
        // Hidden while the ghosts stand in for them, not taken down, so they are back at once when placing ends.
        pieces.isEnabled = model.alignment.showsPieces && !(isPlacing && model.piecesShownWhilePlacing.isEmpty)
        paint.isEnabled = model.alignment.showsPieces
        ghosts.isEnabled = model.alignment.showsPieces
        guidance.isEnabled = model.alignment.showsPieces
        changeMarks.isEnabled = model.alignment.showsPieces
        spinners.isEnabled = model.alignment.showsPieces
        if case .confirming = model.alignment.phase {
            pieces.components.set(OpacityComponent(opacity: 0.6))
            paint.components.set(OpacityComponent(opacity: 0.6))
        } else {
            pieces.components.remove(OpacityComponent.self)
            paint.components.remove(OpacityComponent.self)
        }
    }

    /// Looks where the owner is while the room is open, and brings the panel along once they have walked off and
    /// stopped (decision 2106); not while a piece's corners are measured, when it could come between them and a corner.
    private func followOwner() async {
        while !Task.isCancelled {
            if let head = tracking.head() { sizeCards(from: head) }
            if let head = tracking.head(),
                panelFollowing.saw(head, isHeld: model.placement?.isMeasuring == true, at: Date())
            {
                movePanel(facing: head, animated: !reduceMotion)
            }
            try? await Task.sleep(for: Self.panelInterval)
        }
    }

    /// Sizes the cards and spinners at the pieces for the owner's distance from them.
    private func sizeCards(from head: HeadPose) {
        func scale(at point: SIMD3<Double>, now: Float) -> Float {
            let world = root.convert(position: SIMD3<Float>(point), to: nil)
            return Float(CardSize.scale(distance: simd_distance(head.position, SIMD3<Double>(world)), now: Double(now)))
        }
        if let point = model.changeCard?.point {
            let next = scale(at: point, now: changeCardScale)
            if next != changeCardScale { changeCardScale = next }
        }
        if let point = activeGhost?.cardPoint {
            let next = scale(at: point, now: cardScale)
            if next != cardScale { cardScale = next }
        }
        for spinner in spinners.children {
            let next = scale(at: SIMD3<Double>(spinner.position), now: spinner.scale.x)
            if next != spinner.scale.x { spinner.scale = SIMD3(repeating: next) }
        }
    }

    private func dragPanel(by offset: SIMD3<Double>) {
        let start = panelDragStart ?? panelFollowing.position
        panelDragStart = start
        panelFollowing.dragged(to: start + offset)
        movePanel(facing: tracking.head(), animated: false)
    }

    private func dropPanel() {
        panelDragStart = nil
        panelFollowing.dropped(from: tracking.head())
    }

    /// Puts the panel where `panelFollowing` has it, turned to the owner.
    private func movePanel(facing head: HeadPose?, animated: Bool) {
        var transform = panelRoot.transform
        transform.translation = SIMD3<Float>(panelFollowing.position)
        if let head, let yaw = panelFollowing.yaw(toward: head) {
            transform.rotation = simd_quatf(angle: Float(yaw), axis: [0, 1, 0])
        }
        if animated {
            panelRoot.move(to: transform, relativeTo: panelRoot.parent, duration: Self.panelMoveTime)
        } else {
            panelRoot.stopAllAnimations()
            panelRoot.transform = transform
        }
    }

    /// The card at the active ghost's own point for it, turned to the owner; hidden with the ghosts.
    private func placeCard(_ card: Entity?) {
        guard let card else { return }
        // The attachment may not be ready when the room is first made.
        if card.parent == nil {
            card.components.set(BillboardComponent())
            root.addChild(card)
        }
        guard let active = activeGhost, model.alignment.showsPieces else {
            card.isEnabled = false
            return
        }
        card.isEnabled = true
        card.position = SIMD3<Float>(active.cardPoint)
        card.scale = SIMD3(repeating: cardScale)
    }

    /// Change Pieces' card at the chosen piece, its lower edge in one place as what it says grows; turned to the owner.
    private func placeChangeCard(_ card: ViewAttachmentEntity?) {
        guard let card else { return }
        if card.parent == nil {
            card.components.set(BillboardComponent())
            root.addChild(card)
        }
        guard let place = model.changeCard, model.alignment.showsPieces else {
            card.isEnabled = false
            return
        }
        card.isEnabled = true
        card.scale = SIMD3(repeating: changeCardScale)
        let size = card.attachment.bounds.extents * changeCardScale
        card.position = SIMD3<Float>(place.middle(width: Double(size.x), height: Double(size.y)))
    }

    private func placeSpinners(_ attachment: (String) -> Entity?) {
        let shown = Set(spinning.map { ChangeEntities.spinnerPrefix + $0 })
        for old in Array(spinners.children) where !shown.contains(old.name) { old.removeFromParent() }
        for piece in model.pieces + model.fadedPieces where spinning.contains(piece.itemID) {
            let name = ChangeEntities.spinnerPrefix + piece.itemID
            guard let spinner = attachment(name) else { continue }
            if spinner.parent == nil {
                spinner.name = name
                spinner.components.set(BillboardComponent())
                spinners.addChild(spinner)
            }
            spinner.position = ChangeEntities.spinnerPoint(piece)
        }
    }

    private var isPlacing: Bool { model.placement != nil }

    private var isChanging: Bool { model.changing != nil }

    private var spinning: [String] { model.changing?.spinning.sorted() ?? [] }

    private var chosenPieces: [PlacedPiece] {
        guard let changing = model.changing else { return [] }
        return (model.pieces + model.fadedPieces).filter { changing.selection.contains($0.itemID) }
    }

    /// The pieces that may be chosen, with the name VoiceOver reads; none outside the mode, so none takes a pinch.
    private var choosable: [String: String] {
        guard isChanging, let layout = model.scene?.message.layout else { return [:] }
        return Dictionary(
            layout.items.map { ($0.id, $0.name) },
            uniquingKeysWith: { first, _ in first })
    }

    private var activeGhost: PlacementGhost? {
        model.placementGhosts.first { $0.strength == .active }
    }

    private var ghostModelKey: GhostModelStore.Key? { GhostModelStore.Key(activeGhost) }

    /// The guidance as it is drawn: no point or color of it depends on where the owner faces or on the time, so neither
    /// is given, and it changes only when the drawing does.
    private var drawnGuidance: PlacementGuidance? {
        model.placementGuidance(facingWorld: nil, now: .distantPast)
    }

    private var piecesState: PiecesState {
        PiecesState(
            sendID: model.scene?.message.sendID, pieces: drawnPieces, paintedRugs: paintedRugs, choosable: choosable,
            muted: model.changing?.muted ?? [], faded: model.fadedPieces)
    }

    /// The scene's pieces, or while placing those shown beside the ghosts. With none of those the scene's stay built,
    /// an edit from the Mac included, and `place()` hides them.
    private var drawnPieces: [PlacedPiece] {
        let whilePlacing = model.piecesShownWhilePlacing
        return isPlacing && !whilePlacing.isEmpty ? whilePlacing : model.pieces
    }

    private var paintedRugs: Set<String> {
        Set(model.paint.rugs.map(\.itemID))
    }

    /// World from room: the room's anchor when it is anchored and the anchor is known, else where the alignment puts it.
    private func rootMatrix() -> simd_float4x4? {
        switch model.alignment.phase {
        case .trackingLost:
            // Nothing shows while lost; with the anchor gone there is no place to draw the room (decision 533).
            guard let id = model.rememberedAnchorID, let anchor = tracking.anchors[id] else { return nil }
            return anchor.transform
        case .anchored:
            if let id = model.rememberedAnchorID, let anchor = tracking.anchors[id] { return anchor.transform }
        default:
            break
        }
        guard let transform = model.alignment.outlineTransform else { return nil }
        return simd_float4x4(AnchorPose.matrix(transform, floorHeight: tracking.floorHeight))
    }

    /// The scene's outline at once, since it waits for nothing, and its pieces, built apart and swapped in only if this
    /// scene is still the one shown when their models have loaded, so two rebuilds that overlap leave no stray pieces
    /// (decision 533).
    private func rebuild() async {
        let state = piecesState
        outline.children.removeAll()
        if let room = model.scene?.message.room { outline.addChild(FloorOutline.make(room)) }
        let newPieces = Entity()
        if model.scene != nil {
            await pieceModels.load(for: state.pieces + state.faded)
            // An older rebuild must not drop the pictures a newer one has loaded.
            guard !Task.isCancelled, piecesState == state else { return }
            await pictures.load((state.pieces + state.faded).compactMap(\.picture?.file))
            guard !Task.isCancelled, piecesState == state else { return }
            newPieces.addChild(
                PieceEntities.make(
                    state.pieces, painted: state.paintedRugs, muted: state.muted, choosable: state.choosable,
                    models: pieceModels, pictures: pictures))
            if !state.faded.isEmpty {
                let faded = PieceEntities.make(
                    state.faded, muted: Set(state.faded.map(\.itemID)),
                    choosable: Dictionary(
                        state.faded.map { ($0.itemID, PieceChangingText.removed) },
                        uniquingKeysWith: { first, _ in first }), models: pieceModels, pictures: pictures)
                faded.components.set(OpacityComponent(opacity: ChangeEntities.fadedOpacity))
                newPieces.addChild(faded)
            }
        }
        pieces.children.removeAll()
        pieces.addChild(newPieces)
    }

    /// The ghosts as they are now, with the active one's model if it has loaded: nothing here waits, so the old ones go
    /// and the new ones come in one frame. None are left when placing ends, nor is anything a tap could land on.
    private func rebuildGhosts() {
        ghosts.children.removeAll()
        ghosts.addChild(GhostEntities.make(model.placementGhosts, models: ghostModels))
    }

    /// Loads the active ghost's model apart from the ghosts, which are drawn again once it is ready.
    private func loadGhostModel() async {
        if let key = ghostModelKey, await ghostModels.load(key) { rebuildGhosts() }
    }

    private func rebuildGuidance() {
        guidance.children.removeAll()
        if let drawnGuidance { guidance.addChild(GuidanceEntities.make(drawnGuidance)) }
    }

    /// The paint, built apart and swapped in at once, only if the paint it was built from is still the model's.
    private func rebuildPaint() async {
        let state = PaintState(sendID: model.scene?.message.sendID, paint: model.paint, panels: model.panels)
        let newPaint = Entity()
        if let room = model.scene?.message.room, state.paint != .none {
            newPaint.addChild(
                await PaintEntities.make(
                    state.paint, panels: state.panels, room: room, pieces: model.pieces, textures: textures))
        }
        let now = PaintState(sendID: model.scene?.message.sendID, paint: model.paint, panels: model.panels)
        guard !Task.isCancelled, now == state else { return }
        paint.children.removeAll()
        paint.addChild(newPaint)
    }
}
