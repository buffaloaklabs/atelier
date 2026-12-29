import RealityKit
import SwiftUI

/// The bar under the room's panel that the owner drags it by (decision 2106): an entity of its own, since a drag read
/// inside the panel would move with it.
@MainActor
enum PanelHandle {
    static let name = "panel-handle"
    private static let size = SIMD3<Float>(0.16, 0.012, 0.006)
    /// What a look and a pinch may land on, more than is drawn.
    private static let reach = SIMD3<Float>(0.24, 0.05, 0.02)
    private static let gap: Float = 0.03

    static func make() -> Entity {
        let handle = ModelEntity(
            mesh: .generateBox(size: size, cornerRadius: size.y / 2),
            materials: [UnlitMaterial(color: .white)])
        handle.name = name
        handle.components.set(OpacityComponent(opacity: 0.8))
        handle.components.set(CollisionComponent(shapes: [.generateBox(size: reach)]))
        handle.components.set(InputTargetComponent())
        handle.components.set(HoverEffectComponent())
        var accessibility = AccessibilityComponent()
        accessibility.label = "Move the panel"
        accessibility.isAccessibilityElement = true
        handle.components.set(accessibility)
        return handle
    }

    /// Puts it under `panel`, whose height changes with what it says.
    static func place(_ handle: Entity, under panel: ViewAttachmentEntity) {
        handle.position = [0, panel.attachment.bounds.min.y - gap, 0]
    }
}
