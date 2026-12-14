import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import SwiftUI
import simd

/// The room in the real one (decision 528): a root entity in the room's frame, placed where the alignment puts it or
/// at the room's tracked world anchor, holding the outline, the pieces and the paint (decision 847); the alignment
/// panel beside the owner; and a pinch on the real room's mesh, which the two-corner alignment reads.
struct RoomImmersiveView: View {
    static let spaceID = "room"

    let model: HeadsetModel
    let tracking: RoomTracking
    @State private var root = Entity()
    @State private var outline = Entity()
    @State private var pieces = Entity()
    @State private var paint = Entity()
    @State private var textures = TextureStore()

    /// What the paint is built from: rebuilt when any of it changes.
    private struct PaintState: Equatable {
        var sendID: UUID?
        var paint: ScenePaint
        var panels: [WallPanel]
    }

    /// What the pieces are built from: the scene, and the rugs whose image the paint draws in place of their box.
    private struct PiecesState: Equatable {
        var sendID: UUID?
        var paintedRugs: Set<String>
    }

    var body: some View {
        RealityView { content, attachments in
            root.addChild(outline)
            root.addChild(pieces)
            root.addChild(paint)
            content.add(root)
            content.add(tracking.meshRoot)
            if let panel = attachments.entity(for: "panel") {
                panel.position = [0, 1.2, -0.8]
                content.add(panel)
            }
        } update: { _, _ in
            place()
        } attachments: {
            Attachment(id: "panel") {
                AlignmentPanel(model: model, tracking: tracking)
            }
        }
        .gesture(
            SpatialTapGesture().targetedToAnyEntity().onEnded { value in
                guard value.entity.name == RoomTracking.meshName else { return }
                let point = value.convert(value.location3D, from: .local, to: .scene)
                model.alignment.pinched(Vec2(x: Double(point.x), z: Double(point.z)))
            }
        )
        .task { await tracking.run(model: model) }
        .task(id: PiecesState(sendID: model.scene?.message.sendID, paintedRugs: paintedRugs)) { await rebuild() }
        .task(id: PaintState(sendID: model.scene?.message.sendID, paint: model.paint, panels: model.panels)) {
            await rebuildPaint()
        }
        .task(id: model.rememberedAnchorID) { tracking.syncAnchor(model: model) }
        .onAppear { tracking.isOpen = true }
        .onDisappear {
            tracking.stop()
            tracking.isOpen = false
        }
    }

    /// Where the root is, what shows, and how translucent the pieces are.
    private func place() {
        guard let matrix = rootMatrix() else {
            root.isEnabled = false
            return
        }
        root.isEnabled = true
        root.transform = Transform(matrix: matrix)
        outline.isEnabled = model.alignment.showsOutline
        pieces.isEnabled = model.alignment.showsPieces
        paint.isEnabled = model.alignment.showsPieces
        if case .confirming = model.alignment.phase {
            pieces.components.set(OpacityComponent(opacity: 0.6))
            paint.components.set(OpacityComponent(opacity: 0.6))
        } else {
            pieces.components.remove(OpacityComponent.self)
            paint.components.remove(OpacityComponent.self)
        }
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

    /// The scene's outline and pieces, built apart and swapped in at once, only if this scene is still the one shown
    /// when they are ready, so two rebuilds that overlap leave no stray pieces (decision 533).
    private func rebuild() async {
        let sendID = model.scene?.message.sendID
        let placed = model.pieces
        let painted = paintedRugs
        let newOutline = Entity()
        let newPieces = Entity()
        if let scene = model.scene {
            newOutline.addChild(FloorOutline.make(scene.message.room))
            newPieces.addChild(await PieceEntities.make(placed, painted: painted))
        }
        guard !Task.isCancelled, model.scene?.message.sendID == sendID, paintedRugs == painted else { return }
        outline.children.removeAll()
        pieces.children.removeAll()
        outline.addChild(newOutline)
        pieces.addChild(newPieces)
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
