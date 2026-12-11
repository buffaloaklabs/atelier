import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import UIKit

/// A scene's pieces as entities in the room's frame (decision 528): each at Core's `ItemPose`, its model filling the
/// item's size through Core's `ModelFit.fill`, the same placement `USDExporter` uses, or a box (ruling 16).
@MainActor
enum PieceEntities {
    /// Every piece, under one entity in the room's frame.
    static func make(_ pieces: [PlacedPiece]) async -> Entity {
        let root = Entity()
        for piece in pieces {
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
        return item
    }

    /// The model, scaled and moved inside its item's frame; nil when it cannot be loaded or has no size, so a box shows.
    private static func model(_ file: URL, size: ItemSize) async -> Entity? {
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

    /// A neutral, translucent box standing on y = 0, with a darker strip on its front (+z).
    private static func box(width: Double, height: Double, depth: Double) -> Entity {
        let body = ModelEntity(
            mesh: .generateBox(width: Float(width), height: Float(height), depth: Float(depth)),
            materials: [UnlitMaterial(color: UIColor(white: 0.82, alpha: 0.55))])
        body.position = [0, Float(height / 2), 0]
        let stripDepth: Float = 0.02
        let strip = ModelEntity(
            mesh: .generateBox(width: Float(width), height: Float(height), depth: stripDepth),
            materials: [UnlitMaterial(color: UIColor(white: 0.35, alpha: 0.75))])
        strip.position = [0, 0, Float(depth / 2) - stripDepth / 2 + 0.001]
        body.addChild(strip)
        return body
    }
}
