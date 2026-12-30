import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import UIKit

/// What Change Pieces draws over the pieces (decision 2115): a shape a look and a pinch may land on, only while the mode
/// is open; gray for a piece being worked on; and the chosen pieces' edges.
@MainActor
enum ChangeEntities {
    static let namePrefix = "change:"
    static let spinnerPrefix = "spinner:"
    private static let edgeThickness: Float = 0.006
    private static let mutedOpacity: Float = 0.6
    static let fadedOpacity: Float = 0.2

    /// Makes `item` one the owner may choose.
    static func makeChoosable(_ item: Entity, piece: PlacedPiece, name: String) {
        item.name = namePrefix + piece.itemID
        let height = max(Float(piece.pose.boxHeight), 0.03)
        let shape = ShapeResource.generateBox(
            width: Float(piece.size.width), height: height, depth: Float(piece.size.depth)
        )
        .offsetBy(translation: [0, height / 2, 0])
        item.components.set(CollisionComponent(shapes: [shape]))
        item.components.set(InputTargetComponent())
        item.components.set(HoverEffectComponent())
        var accessibility = AccessibilityComponent()
        accessibility.label = LocalizedStringResource(stringLiteral: name)
        accessibility.isAccessibilityElement = true
        accessibility.traits = .button
        item.components.set(accessibility)
    }

    /// Draws everything under `entity` in one translucent gray, its shape kept.
    static func mute(_ entity: Entity) {
        if var model = entity.components[ModelComponent.self] {
            var gray = PhysicallyBasedMaterial()
            gray.baseColor = .init(tint: UIColor(white: 0.55, alpha: 1))
            gray.roughness = 0.9
            gray.metallic = 0.0
            gray.blending = .transparent(opacity: .init(floatLiteral: mutedOpacity))
            model.materials = Array(repeating: gray, count: max(model.materials.count, 1))
            entity.components.set(model)
        }
        for child in entity.children { mute(child) }
    }

    /// The edges of each chosen piece's box, in the room's frame.
    static func edges(of pieces: [PlacedPiece]) -> Entity {
        let root = Entity()
        let material = GuideShapes.material(.systemBlue)
        for piece in pieces {
            let item = Entity()
            item.position = SIMD3<Float>(piece.pose.translation)
            item.orientation = simd_quatf(angle: Float(piece.pose.yawDegrees * .pi / 180), axis: [0, 1, 0])
            let x = Float(piece.size.width / 2)
            let y = Float(piece.pose.boxHeight)
            let z = Float(piece.size.depth / 2)
            let corners: [SIMD3<Float>] = [[-x, 0, -z], [x, 0, -z], [x, 0, z], [-x, 0, z]]
            for index in corners.indices {
                let from = corners[index]
                let to = corners[(index + 1) % corners.count]
                let up = SIMD3<Float>(0, y, 0)
                for (start, end) in [(from, to), (from + up, to + up), (from, from + up)] {
                    item.addChild(
                        GuideShapes.line(from: start, to: end, thickness: edgeThickness, material: material))
                }
            }
            root.addChild(item)
        }
        return root
    }

    /// Where a piece's spinner is: just over it.
    static func spinnerPoint(_ piece: PlacedPiece) -> SIMD3<Float> {
        SIMD3<Float>(piece.pose.translation) + [0, Float(piece.pose.boxHeight) + 0.06, 0]
    }
}
