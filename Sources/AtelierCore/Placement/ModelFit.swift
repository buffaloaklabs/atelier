import Foundation

/// Where an item's own frame sits in the room: at its position and elevation, turned by its yaw about +y, with its box
/// (or its model) centered on the origin, front toward +z, from y = 0 up. The USDZ exporter and the headset both place
/// items through it (decision 522).
public struct ItemPose: Sendable, Equatable {
    /// How high a rug is drawn, whatever its `size.height`.
    public static let rugHeight = 0.01

    /// (position.x, elevation, position.z).
    public var translation: SIMD3<Double>
    /// The turn about +y, counterclockwise from above, applied before the translation.
    public var yawDegrees: Double
    /// `rugHeight` for a rug, more for one the headset draws over another (decision 1607), else `size.height`.
    public var boxHeight: Double

    public init(item: PlacedItem) {
        translation = SIMD3(item.position.x, item.elevation, item.position.z)
        yawDegrees = item.yawDegrees
        boxHeight = Self.boxHeight(of: item.kind, size: item.size)
    }

    /// The placement guide's ghost: `target`'s pose, moved by its wall's snap, on its designed elevation
    /// (decision 1302).
    public init(target: PlacementTarget) {
        translation = SIMD3(target.pose.center.x, target.pose.elevation ?? 0, target.pose.center.z)
        yawDegrees = target.pose.yawDegrees ?? 0
        boxHeight = Self.boxHeight(of: target.kind, size: target.size)
    }

    private static func boxHeight(of kind: FurnitureKind, size: ItemSize) -> Double {
        kind == .rug ? rugHeight : size.height
    }
}

/// How a piece's model is scaled and moved, inside its item's frame, so its bounds fill the item's size standing on
/// y = 0 and centered (decision 522). Applied scale first, then translation.
public struct ModelFit: Sendable, Equatable {
    /// Item size over the bounds' extent, per axis: x width, y height, z depth.
    public var scale: SIMD3<Double>
    /// `-scale * (center.x, min.y, center.z)`.
    public var translation: SIMD3<Double>

    public init(scale: SIMD3<Double>, translation: SIMD3<Double>) {
        self.scale = scale
        self.translation = translation
    }

    /// The fit that fills `size` with a model whose bounds (in the space they are measured in) run from `min` to
    /// `max`, standing on y = 0 and centered; nil when any extent is not positive and finite.
    public static func fill(size: ItemSize, min: SIMD3<Double>, max: SIMD3<Double>) -> ModelFit? {
        let extent = max - min
        for axis in 0..<3 where !(extent[axis] > 0 && extent[axis].isFinite) {
            return nil
        }
        let scale = SIMD3(size.width / extent.x, size.height / extent.y, size.depth / extent.z)
        let center = (min + max) / 2
        return ModelFit(scale: scale, translation: SIMD3(-scale.x * center.x, -scale.y * min.y, -scale.z * center.z))
    }
}
