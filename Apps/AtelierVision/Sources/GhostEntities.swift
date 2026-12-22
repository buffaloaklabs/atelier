import AtelierCore
import AtelierVisionKit
import Foundation
import RealityKit
import UIKit

/// The placement mode's ghosts as entities in the room's frame (decision 1304): each item's box at Core's `ItemPose`,
/// drawn as its twelve edges, with what its class and strength add. Every place, color and strength is the ghost's
/// own; the measures here say only how thick, large and opaque a thing is drawn.
@MainActor
enum GhostEntities {
    /// Each ghost's box is named this and its item's ID, and takes taps.
    static let namePrefix = "ghost:"

    static let activeThickness: Float = 0.006
    static let quietThickness: Float = 0.003
    static let plumbThickness: Float = 0.004
    static let waitingOpacity: Float = 0.4
    static let skippedOpacity: Float = 0.25
    static let fillOpacity: Float = 0.35
    static let modelOpacity: Float = 0.25
    /// How high above the floor a fill, a check and a ring are drawn.
    static let floorLift: Float = 0.01
    static let ringRadius: Float = 0.15
    static let markRadius: Float = 0.02
    static let markNumberSize: CGFloat = 0.025
    /// A check's width, and the most of its footprint's or face's shorter side it takes.
    static let checkWidth: Float = 0.2
    static let checkShare: Float = 0.5
    /// The front marker's length out from the front edge, and the most of either side it takes, as the plan's marker.
    static let frontMarkerLength: Float = 0.14
    static let frontMarkerShare: Float = 0.35
    /// Half the front marker's width over its length.
    static let frontMarkerSpread: Float = 0.8
    static let skippedColor = UIColor(white: 0.6, alpha: 1)

    /// Every ghost, under one entity in the room's frame, the active one with its model when `models` has loaded it.
    static func make(_ ghosts: [PlacementGhost], models: GhostModelStore) -> Entity {
        let root = Entity()
        for ghost in ghosts {
            root.addChild(make(ghost, models: models))
        }
        return root
    }

    /// The ghost's box in its item's frame, and beside it what stands at points in the room's: marks, line and ring.
    private static func make(_ ghost: PlacementGhost, models: GhostModelStore) -> Entity {
        let root = Entity()
        let item = box(ghost)
        root.addChild(item)
        let color = UIColor(ghost.color)
        switch ghost.strength {
        case .active:
            switch ghost.placementClass {
            case .floor: addFootprint(of: ghost, color: color, to: item)
            case .wall: addFace(of: ghost, color: color, to: item)
            case .ceiling, .surface: break
            }
            for (index, mark) in ghost.marks.enumerated() {
                root.addChild(self.mark(number: index + 1, at: SIMD3<Float>(mark), color: color))
            }
            if let model = models.model(for: ghost) {
                model.components.set(OpacityComponent(opacity: modelOpacity))
                item.addChild(model)
            }
        case .placed: addCheck(to: item, ghost: ghost, color: color)
        case .waiting, .skipped: break
        }
        if ghost.placementClass == .ceiling { addPlumbLine(of: ghost, color: color, to: root) }
        return root
    }

    /// The box as its twelve edges, at the item's pose, with the shape a look and a pinch choose it by.
    private static func box(_ ghost: PlacementGhost) -> Entity {
        let item = Entity()
        item.name = namePrefix + ghost.itemID
        item.position = SIMD3<Float>(ghost.pose.translation)
        item.orientation = simd_quatf(angle: Float(ghost.pose.yawDegrees * .pi / 180), axis: [0, 1, 0])
        let size = SIMD3<Float>(Float(ghost.size.width), Float(ghost.pose.boxHeight), Float(ghost.size.depth))
        let shape = ShapeResource.generateBox(size: size).offsetBy(translation: [0, size.y / 2, 0])
        item.components.set(CollisionComponent(shapes: [shape]))
        item.components.set(InputTargetComponent())

        let thickness = ghost.strength == .active ? activeThickness : quietThickness
        let material =
            switch ghost.strength {
            case .active, .placed: GuideShapes.material(UIColor(ghost.color))
            case .waiting: GuideShapes.material(UIColor(ghost.color), opacity: waitingOpacity)
            case .skipped: GuideShapes.material(skippedColor, opacity: skippedOpacity)
            }
        let bottom: [SIMD3<Float>] = [
            [-size.x / 2, 0, size.z / 2], [size.x / 2, 0, size.z / 2], [size.x / 2, 0, -size.z / 2],
            [-size.x / 2, 0, -size.z / 2],
        ]
        let top = bottom.map { $0 + [0, size.y, 0] }
        for index in 0..<4 {
            let next = (index + 1) % 4
            for (start, end) in [
                (bottom[index], bottom[next]), (top[index], top[next]), (bottom[index], top[index]),
            ] {
                item.addChild(GuideShapes.line(from: start, to: end, thickness: thickness, material: material))
            }
        }
        return item
    }

    /// An active floor piece's fill, which the real furniture hides as it covers it, and the triangle pointing out of
    /// its front edge, which nothing hides.
    private static func addFootprint(of ghost: PlacementGhost, color: UIColor, to item: Entity) {
        let width = Float(ghost.size.width)
        let depth = Float(ghost.size.depth)
        let height = floorHeight(in: ghost)
        let fill = ModelEntity(
            mesh: .generatePlane(width: width, depth: depth),
            materials: [GuideShapes.material(color, opacity: fillOpacity)])
        fill.position.y = height
        item.addChild(GuideShapes.hiddenBySurroundings(fill))

        guard ghost.hasFront else { return }
        let length = min(frontMarkerLength, min(width, depth) * frontMarkerShare)
        let front = depth / 2
        let triangle: [SIMD3<Float>] = [
            [-length * frontMarkerSpread, height, front], [length * frontMarkerSpread, height, front],
            [0, height, front + length],
        ]
        if let marker = GuideShapes.polygon(triangle, material: GuideShapes.material(color)) { item.addChild(marker) }
    }

    /// An active wall piece's front face.
    private static func addFace(of ghost: PlacementGhost, color: UIColor, to item: Entity) {
        let height = Float(ghost.pose.boxHeight)
        let face = ModelEntity(
            mesh: .generatePlane(width: Float(ghost.size.width), height: height),
            materials: [GuideShapes.material(color, opacity: fillOpacity)])
        face.position = [0, height / 2, Float(ghost.size.depth / 2)]
        item.addChild(face)
    }

    /// A placed piece's check: flat on the floor, upright on a wall piece's face, read from in front; none for the
    /// rest.
    private static func addCheck(to item: Entity, ghost: PlacementGhost, color: UIColor) {
        let width = Float(ghost.size.width)
        let center: SIMD3<Float>
        let up: SIMD3<Float>
        let side: Float
        switch ghost.placementClass {
        case .floor:
            center = [0, floorHeight(in: ghost), 0]
            up = [0, 0, -1]
            side = min(width, Float(ghost.size.depth))
        case .wall:
            let height = Float(ghost.pose.boxHeight)
            center = [0, height / 2, Float(ghost.size.depth / 2)]
            up = [0, 1, 0]
            side = min(width, height)
        case .ceiling, .surface: return
        }
        let wide = min(checkWidth, side * checkShare)
        let points = [SIMD2<Float>(-0.5, 0), [-0.15, -0.35], [0.5, 0.35]].map {
            center + ([$0.x, 0, 0] + up * $0.y) * wide
        }
        let material = GuideShapes.material(color)
        for (start, end) in zip(points, points.dropFirst()) {
            item.addChild(GuideShapes.line(from: start, to: end, thickness: activeThickness, material: material))
        }
    }

    /// A ceiling piece's line from its box's center to the floor, while active or waiting, and the ring and cross at
    /// its floor target, while active or placed.
    private static func addPlumbLine(of ghost: PlacementGhost, color: UIColor, to root: Entity) {
        if ghost.strength == .active || ghost.strength == .waiting {
            let foot = SIMD3<Float>(Float(ghost.pose.translation.x), 0, Float(ghost.pose.translation.z))
            let center = foot + [0, Float(ghost.pose.translation.y + ghost.pose.boxHeight / 2), 0]
            let opacity = ghost.strength == .active ? 1 : waitingOpacity
            root.addChild(
                GuideShapes.line(
                    from: center, to: foot, thickness: plumbThickness,
                    material: GuideShapes.material(color, opacity: opacity)))
        }
        guard ghost.strength == .active || ghost.strength == .placed, let target = ghost.floorTarget else { return }
        let thickness = ghost.strength == .active ? activeThickness : quietThickness
        let material = GuideShapes.material(color)
        let center = SIMD3<Float>(Float(target.x), floorLift, Float(target.z))
        let ring = GuideShapes.arc(center: center, start: [ringRadius, 0, 0], axis: [0, 1, 0], degrees: 360)
        for (start, end) in zip(ring, ring.dropFirst()) {
            root.addChild(GuideShapes.line(from: start, to: end, thickness: thickness, material: material))
        }
        for arm in [SIMD3<Float>(ringRadius, 0, 0), [0, 0, ringRadius]] {
            root.addChild(
                GuideShapes.line(from: center - arm, to: center + arm, thickness: thickness, material: material))
        }
    }

    /// A point to pinch: a sphere, its number in front of it and always turned to the owner.
    private static func mark(number: Int, at point: SIMD3<Float>, color: UIColor) -> Entity {
        let mark = ModelEntity(mesh: .generateSphere(radius: markRadius), materials: [GuideShapes.material(color)])
        mark.position = point
        mark.components.set(BillboardComponent())
        let text = ModelEntity(
            mesh: .generateText(
                String(number), extrusionDepth: 0.001, font: .boldSystemFont(ofSize: markNumberSize)),
            materials: [GuideShapes.material(.black)])
        let center = text.visualBounds(relativeTo: text).center
        text.position = [-center.x, -center.y, markRadius]
        mark.addChild(text)
        return mark
    }

    /// `floorLift` above the room's floor, in the item's own frame.
    private static func floorHeight(in ghost: PlacementGhost) -> Float {
        floorLift - Float(ghost.pose.translation.y)
    }
}

/// The active ghost's model, loaded once and copied into each rebuild, so that a new color never waits for a file and
/// the ghosts are drawn before their model is ready (decision 1304).
@MainActor
final class GhostModelStore {
    /// What a loaded model depends on: its file, and the size it fills.
    struct Key: Equatable {
        var file: URL
        var size: ItemSize

        init?(_ ghost: PlacementGhost?) {
            guard let ghost, let file = ghost.model else { return nil }
            self.file = file
            size = ghost.size
        }
    }

    private var loaded: (key: Key, model: Entity)?

    /// A copy of the ghost's model; nil until it has loaded, and for a ghost with none.
    func model(for ghost: PlacementGhost) -> Entity? {
        guard let loaded, loaded.key == Key(ghost) else { return nil }
        return loaded.model.clone(recursive: true)
    }

    /// Loads `key`'s model in place of the last one; whether there is a new one to draw.
    func load(_ key: Key) async -> Bool {
        guard loaded?.key != key else { return false }
        guard let model = await PieceEntities.model(key.file, size: key.size), !Task.isCancelled else { return false }
        loaded = (key, model)
        return true
    }

    func removeAll() {
        loaded = nil
    }
}

/// The lines and flat shapes the ghosts and the guidance are drawn with, unlit, so a color reads the same in any light.
@MainActor
enum GuideShapes {
    /// The most of an arc one straight piece of it turns.
    static let arcStepDegrees = 7.5
    /// How far a polygon's two faces stand from its plane: clear of a fill drawn in that plane.
    static let polygonHalfThickness: Float = 0.001
    private static let unitBox = MeshResource.generateBox(size: 1)

    static func material(_ color: UIColor, opacity: Float = 1) -> UnlitMaterial {
        var material = UnlitMaterial(color: color)
        if opacity < 1 { material.blending = .transparent(opacity: .init(floatLiteral: opacity)) }
        return material
    }

    /// `entity` under a parent that the real furniture hides, as the paint is hidden (decision 847).
    static func hiddenBySurroundings(_ entity: Entity) -> Entity {
        let hidden = Entity()
        hidden.components.set(EnvironmentBlendingComponent(preferredBlendingMode: .occluded(by: .surroundings)))
        hidden.addChild(entity)
        return hidden
    }

    /// A straight line, square in section, half its thickness past each end so that lines meeting at a corner join.
    static func line(
        from start: SIMD3<Float>, to end: SIMD3<Float>, thickness: Float, material: UnlitMaterial
    ) -> Entity {
        let line = ModelEntity(mesh: unitBox, materials: [material])
        let length = simd_distance(start, end)
        line.position = (start + end) / 2
        line.scale = [length + thickness, thickness, thickness]
        if length > 0 { line.orientation = simd_quatf(from: [1, 0, 0], to: (end - start) / length) }
        return line
    }

    /// The points of an arc about `axis` from `center + start`, counterclockwise for positive `degrees` as seen with
    /// `axis` toward the viewer.
    static func arc(center: SIMD3<Float>, start: SIMD3<Float>, axis: SIMD3<Float>, degrees: Double) -> [SIMD3<Float>] {
        let steps = max(1, Int((abs(degrees) / arcStepDegrees).rounded(.up)))
        return (0...steps).map { step in
            let radians = Float(degrees * .pi / 180) * Float(step) / Float(steps)
            return center + simd_quatf(angle: radians, axis: axis).act(start)
        }
    }

    /// A solid convex polygon seen from both sides; nil with fewer than three points or no area.
    static func polygon(_ points: [SIMD3<Float>], material: UnlitMaterial) -> Entity? {
        guard points.count >= 3 else { return nil }
        var normal = SIMD3<Float>()
        for index in 2..<points.count {
            normal += simd_cross(points[index - 1] - points[0], points[index] - points[0])
        }
        guard simd_length(normal) > 0 else { return nil }
        normal = simd_normalize(normal)
        let count = UInt32(points.count)
        var indices: [UInt32] = []
        for index in 2..<count {
            indices += [0, index - 1, index]
            indices += [count, count + index, count + index - 1]
        }
        var descriptor = MeshDescriptor(name: "polygon")
        descriptor.positions = MeshBuffers.Positions(
            points.map { $0 + normal * polygonHalfThickness } + points.map { $0 - normal * polygonHalfThickness })
        descriptor.normals = MeshBuffers.Normals(
            Array(repeating: normal, count: points.count) + Array(repeating: -normal, count: points.count))
        descriptor.primitives = .triangles(indices)
        guard let mesh = try? MeshResource.generate(from: [descriptor]) else { return nil }
        return ModelEntity(mesh: mesh, materials: [material])
    }

    /// A cone whose point is at `tip`, pointing along `direction`, a unit vector.
    static func head(
        tip: SIMD3<Float>, direction: SIMD3<Float>, length: Float, radius: Float, material: UnlitMaterial
    ) -> Entity {
        let head = ModelEntity(mesh: .generateCone(height: length, radius: radius), materials: [material])
        head.position = tip - direction * (length / 2)
        head.orientation = simd_quatf(from: [0, 1, 0], to: direction)
        return head
    }
}

extension UIColor {
    convenience init(_ color: PlacementColor) {
        self.init(red: CGFloat(color.red), green: CGFloat(color.green), blue: CGFloat(color.blue), alpha: 1)
    }
}
