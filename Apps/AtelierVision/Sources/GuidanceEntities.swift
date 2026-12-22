import AtelierVisionKit
import Foundation
import RealityKit
import UIKit

/// The active piece's guidance as entities in the room's frame (decision 1304): where it was measured, how much of its
/// place it covers, and the way and the turn still to make, each where the guidance's points say, on the floor, on what
/// a surface piece stands on or on a wall piece's front. Nothing hides them but the covered part of a floor piece,
/// which the real furniture hides as it does the ghost's fill.
@MainActor
enum GuidanceEntities {
    static let outlineThickness: Float = 0.003
    /// The dot that stands for a piece measured by one pinch, which has no outline.
    static let centerRadius: Float = 0.01
    static let arrowThickness: Float = 0.01
    static let arcThickness: Float = 0.006
    static let arcRadius: Float = 0.3
    /// An arrow's or arc's head, and the most of its length the head takes.
    static let headLength: Float = 0.06
    static let headShare: Float = 0.5
    /// A head's radius over its length.
    static let headSpread: Float = 0.4

    static func make(_ guidance: PlacementGuidance) -> Entity {
        let root = Entity()
        let material = GuideShapes.material(UIColor(guidance.color))
        let outline = guidance.measuredOutline.map { SIMD3<Float>($0) }
        addOutline(outline, to: root)
        if let covered = GuideShapes.polygon(guidance.covered.map { SIMD3<Float>($0) }, material: material) {
            root.addChild(guidance.placementClass == .floor ? GuideShapes.hiddenBySurroundings(covered) : covered)
        }
        if let arrow = guidance.arrow {
            addArrow(from: SIMD3<Float>(arrow.from), to: SIMD3<Float>(arrow.to), material: material, to: root)
        }
        if let arc = guidance.arc { addArc(arc, outline: outline, material: material, to: root) }
        return root
    }

    private static func addOutline(_ outline: [SIMD3<Float>], to root: Entity) {
        let white = GuideShapes.material(.white)
        if outline.count == 1 {
            let center = ModelEntity(mesh: .generateSphere(radius: centerRadius), materials: [white])
            center.position = outline[0]
            root.addChild(center)
            return
        }
        for (start, end) in zip(outline, outline.dropFirst() + outline.prefix(1)) {
            root.addChild(GuideShapes.line(from: start, to: end, thickness: outlineThickness, material: white))
        }
    }

    /// A shaft with a head whose point is at `end`.
    private static func addArrow(
        from start: SIMD3<Float>, to end: SIMD3<Float>, material: UnlitMaterial, to root: Entity
    ) {
        let length = simd_distance(start, end)
        guard length > 0 else { return }
        let direction = (end - start) / length
        let head = min(headLength, length * headShare)
        root.addChild(
            GuideShapes.line(
                from: start, to: end - direction * head, thickness: min(arrowThickness, head * headSpread),
                material: material))
        root.addChild(
            GuideShapes.head(
                tip: end, direction: direction, length: head, radius: head * headSpread, material: material))
    }

    /// A segment of a ring about the measured corner, from the measured front or top edge to where that edge has to
    /// turn, with a head at its end.
    private static func addArc(
        _ arc: PlacementArc, outline: [SIMD3<Float>], material: UnlitMaterial, to root: Entity
    ) {
        guard outline.count == 4 else { return }
        let edge = outline[1] - outline[0]
        // Up from the floor, or out of the wall toward whoever faces the piece: its right crossed with its up.
        let out = arc.onWall ? simd_cross(edge, outline[0] - outline[3]) : [0, 1, 0]
        guard simd_length(edge) > 0, simd_length(out) > 0, arc.degrees != 0 else { return }
        let axis = simd_normalize(out)
        let length = min(headLength, arcRadius * Float(abs(arc.degrees) * .pi / 180) * headShare)
        // The ring stops at the head's base, so that the head's point is the end of the turn.
        let headDegrees = Double(length / arcRadius) * 180 / .pi
        let ringDegrees = arc.degrees - (arc.degrees > 0 ? headDegrees : -headDegrees)
        func ring(_ degrees: Double) -> [SIMD3<Float>] {
            GuideShapes.arc(
                center: SIMD3<Float>(arc.corner), start: simd_normalize(edge) * arcRadius, axis: axis, degrees: degrees)
        }
        let points = ring(ringDegrees)
        let thickness = min(arcThickness, length * headSpread)
        for (start, end) in zip(points, points.dropFirst()) {
            root.addChild(GuideShapes.line(from: start, to: end, thickness: thickness, material: material))
        }
        guard let base = points.last, let tip = ring(arc.degrees).last else { return }
        root.addChild(
            GuideShapes.head(
                tip: tip, direction: simd_normalize(tip - base), length: length, radius: length * headSpread,
                material: material))
    }
}
