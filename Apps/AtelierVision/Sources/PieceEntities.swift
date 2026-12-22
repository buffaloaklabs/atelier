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
    static func make(_ pieces: [PlacedPiece], painted: Set<String> = []) async -> Entity {
        let root = Entity()
        for piece in pieces where !painted.contains(piece.itemID) {
            root.addChild(await make(piece))
        }
        return root
    }

    static func make(_ piece: PlacedPiece) async -> Entity {
        let item = Entity()
        item.name = piece.itemID
        item.position = SIMD3<Float>(piece.pose.translation)
        item.orientation = simd_quatf(angle: Float(piece.pose.yawDegrees * .pi / 180), axis: [0, 1, 0])
        if let file = piece.model, let model = await model(file, size: piece.size) {
            item.addChild(model)
        } else {
            item.addChild(box(width: piece.size.width, height: piece.pose.boxHeight, depth: piece.size.depth))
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

    /// A neutral, translucent box standing on y = 0, with a darker strip on its front (+z), lit by the room's light.
    private static func box(width: Double, height: Double, depth: Double) -> Entity {
        let body = ModelEntity(
            mesh: .generateBox(width: Float(width), height: Float(height), depth: Float(depth)),
            materials: [litMaterial(white: 0.82, opacity: 0.55)])
        body.position = [0, Float(height / 2), 0]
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
        material.blending = .transparent(opacity: .init(floatLiteral: opacity))
        return material
    }
}
