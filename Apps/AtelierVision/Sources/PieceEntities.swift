import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import UIKit

/// A scene's pieces as entities in the room's frame (decision 528): each at Core's `ItemPose`, its model filling the
/// item's size through Core's `ModelFit.fill`, the same placement `USDExporter` uses, or a box (ruling 16). Each casts
/// a grounding shadow on the real floor, and a box is lit as a model is (decision 847).
@MainActor
enum PieceEntities {
    /// Every piece, under one entity in the room's frame, but the items in `painted`, whose rug image the paint draws
    /// in place of their box (decision 847).
    /// While pieces are changed, each in `choosable` may be pinched, under the name given, and those in `muted` are
    /// drawn gray and faint (decision 2115).
    static func make(
        _ pieces: [PlacedPiece], painted: Set<String> = [], muted: Set<String> = [], choosable: [String: String] = [:],
        models: PieceModelStore, pictures: TextureStore
    ) -> Entity {
        let root = Entity()
        for piece in pieces where !painted.contains(piece.itemID) || choosable[piece.itemID] != nil {
            // A painted rug being worked on is covered by its gray box.
            let isPaint = painted.contains(piece.itemID) && !muted.contains(piece.itemID)
            let item = isPaint ? place(piece) : make(piece, models: models, pictures: pictures)
            if muted.contains(piece.itemID) { ChangeEntities.mute(item) }
            if let name = choosable[piece.itemID] { ChangeEntities.makeChoosable(item, piece: piece, name: name) }
            root.addChild(item)
        }
        return root
    }

    /// An empty entity where `piece` stands.
    private static func place(_ piece: PlacedPiece) -> Entity {
        let item = Entity()
        item.name = piece.itemID
        item.position = SIMD3<Float>(piece.pose.translation)
        item.orientation = simd_quatf(angle: Float(piece.pose.yawDegrees * .pi / 180), axis: [0, 1, 0])
        return item
    }

    private static func make(_ piece: PlacedPiece, models: PieceModelStore, pictures: TextureStore) -> Entity {
        let item = place(piece)
        if let file = piece.model, let copy = models.copy(of: file), let model = fitted(copy, size: piece.size) {
            item.addChild(model)
            // A rug raised over another stands on a second copy of itself, so it does not float past it.
            if let size = piece.underlay, let copy = models.copy(of: file), let under = fitted(copy, size: size) {
                under.position.y -= Float(piece.lift)
                item.addChild(under)
            }
        } else if let picture = piece.picture, let texture = pictures.loaded(picture.file),
            let art = art(picture, texture: texture, size: piece.size)
        {
            item.addChild(art)
        } else {
            for (index, part) in piece.fallbackBoxes.enumerated() {
                let box = box(width: piece.size.width, height: part.height, depth: part.depth, hasFront: index == 0)
                box.position.y += Float(part.bottom)
                box.position.z += Float(part.centerZ)
                item.addChild(box)
            }
        }
        castShadows(item)
        return item
    }

    /// Gives every entity with a model under `entity` a grounding shadow, so a piece sits on the real floor.
    private static func castShadows(_ entity: Entity) {
        if entity.components.has(ModelComponent.self) {
            entity.components.set(GroundingShadowComponent(castsShadow: true))
        }
        for child in entity.children { castShadows(child) }
    }

    /// The model, scaled and moved inside its item's frame; nil when it cannot be loaded or has no size, so a box shows.
    /// The placement ghosts load theirs through it too (decision 1304).
    static func model(_ file: URL, size: ItemSize) async -> Entity? {
        guard let model = try? await Entity(contentsOf: file) else { return nil }
        return fitted(model, size: size)
    }

    private static func fitted(_ model: Entity, size: ItemSize) -> Entity? {
        let fitted = Entity()
        fitted.addChild(model)
        // Measured relative to a parent of identity scale, never in the world, so no room or item transform enters.
        let bounds = model.visualBounds(relativeTo: fitted)
        guard
            let fit = ModelFit.fill(
                size: size, min: SIMD3<Double>(bounds.min), max: SIMD3<Double>(bounds.max))
        else { return nil }
        fitted.scale = SIMD3<Float>(fit.scale)
        fitted.position = SIMD3<Float>(fit.translation)
        return fitted
    }

    /// Wall art as a solid panel with its picture over its front (+z), clear of the panel's face.
    private static func art(_ picture: PiecePicture, texture: TextureResource, size: ItemSize) -> Entity? {
        let (x, height, z) = (Float(size.width / 2), Float(size.height), Float(size.depth / 2) + 0.001)
        var descriptor = MeshDescriptor(name: "picture")
        descriptor.positions = MeshBuffers.Positions([[-x, 0, z], [x, 0, z], [x, height, z], [-x, height, z]])
        descriptor.normals = MeshBuffers.Normals(Array(repeating: [0, 0, 1], count: 4))
        descriptor.textureCoordinates = MeshBuffers.TextureCoordinates(picture.corners.map { SIMD2<Float>($0) })
        descriptor.primitives = .triangles([0, 1, 2, 0, 2, 3])
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: .white, texture: .init(texture))
        material.roughness = 0.9
        material.metallic = 0.0
        let panel = ModelEntity(
            mesh: .generateBox(width: Float(size.width), height: height, depth: Float(size.depth)),
            materials: [litMaterial(white: 0.82, opacity: 1)])
        panel.position.y = height / 2
        let art = Entity()
        art.addChild(panel)
        art.addChild(ModelEntity(mesh: mesh, materials: [material]))
        return art
    }

    /// A neutral, translucent box standing on y = 0, lit by the room's light, with a darker strip on its front (+z)
    /// when it `hasFront`.
    private static func box(width: Double, height: Double, depth: Double, hasFront: Bool) -> Entity {
        let body = ModelEntity(
            mesh: .generateBox(width: Float(width), height: Float(height), depth: Float(depth)),
            materials: [litMaterial(white: 0.82, opacity: 0.55)])
        body.position = [0, Float(height / 2), 0]
        guard hasFront else { return body }
        let stripDepth: Float = 0.02
        let strip = ModelEntity(
            mesh: .generateBox(width: Float(width), height: Float(height), depth: stripDepth),
            materials: [litMaterial(white: 0.35, opacity: 0.75)])
        strip.position = [0, 0, Float(depth / 2) - stripDepth / 2 + 0.001]
        body.addChild(strip)
        return body
    }

    /// A matte gray the room's light shades, translucent at `opacity`.
    private static func litMaterial(white: Double, opacity: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(white: CGFloat(white), alpha: 1))
        material.roughness = .init(floatLiteral: 0.8)
        material.metallic = .init(floatLiteral: 0)
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return material
    }
}

/// The scene's models as loaded, one a file, kept for the life of the view (decision 1634): an edit on the Mac sends the
/// whole scene again, and six of one chair share a file. A copy shares the original's meshes and textures.
@MainActor
final class PieceModelStore {
    private var loaded: [URL: Entity] = [:]

    /// Loads what `pieces` need and lets go of what they no longer do. A canceled load stops after the file under way,
    /// which is kept, so that edits in quick succession still get through the files. A file that cannot be loaded is
    /// tried again the next time.
    func load(for pieces: [PlacedPiece]) async {
        let loads = ModelLoads(for: pieces, loaded: Set(loaded.keys))
        for file in loads.stale { loaded[file] = nil }
        for file in loads.needed {
            guard !Task.isCancelled else { return }
            if loaded[file] == nil, let model = try? await Entity(contentsOf: file) { loaded[file] = model }
        }
    }

    func copy(of file: URL) -> Entity? { loaded[file]?.clone(recursive: true) }
}
