import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import SwiftUI
import simd

/// The room in the real one (decision 528): a root entity in the room's frame, placed where the alignment puts it or
/// at the room's tracked world anchor, holding the outline and the pieces; the alignment panel beside the owner; and
/// a pinch on the real room's mesh, which the two-corner alignment reads.
struct RoomImmersiveView: View {
    static let spaceID = "room"

    let model: HeadsetModel
    let tracking: RoomTracking
    @State private var root = Entity()
    @State private var outline = Entity()
    @State private var pieces = Entity()

    var body: some View {
        RealityView { content, attachments in
            root.addChild(outline)
            root.addChild(pieces)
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
        .task(id: model.scene?.message.sendID) { await rebuild() }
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
        if case .confirming = model.alignment.phase {
            pieces.components.set(OpacityComponent(opacity: 0.6))
        } else {
            pieces.components.remove(OpacityComponent.self)
        }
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
        let newOutline = Entity()
        let newPieces = Entity()
        if let scene = model.scene {
            newOutline.addChild(FloorOutline.make(scene.message.room))
            newPieces.addChild(await PieceEntities.make(placed))
        }
        guard !Task.isCancelled, model.scene?.message.sendID == sendID else { return }
        outline.children.removeAll()
        pieces.children.removeAll()
        outline.addChild(newOutline)
        pieces.addChild(newPieces)
    }
}
