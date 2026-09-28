import Foundation

/// An axis-aligned rectangle on the floor plane.
public struct BoundingBox: Codable, Sendable, Hashable {
    public var min: Vec2
    public var max: Vec2

    public init(min: Vec2, max: Vec2) {
        self.min = min
        self.max = max
    }

    /// The smallest box holding every point, or a zero box at the origin when there are none.
    public init(enclosing points: [Vec2]) {
        guard let first = points.first else {
            self.init(min: .zero, max: .zero)
            return
        }
        var low = first
        var high = first
        for point in points.dropFirst() {
            low = Vec2(x: Swift.min(low.x, point.x), z: Swift.min(low.z, point.z))
            high = Vec2(x: Swift.max(high.x, point.x), z: Swift.max(high.z, point.z))
        }
        self.init(min: low, max: high)
    }

    public var width: Double { max.x - min.x }
    public var depth: Double { max.z - min.z }
    public var center: Vec2 { (min + max) * 0.5 }

    public func contains(_ point: Vec2) -> Bool {
        point.x >= min.x && point.x <= max.x && point.z >= min.z && point.z <= max.z
    }

    public func contains(_ other: BoundingBox) -> Bool {
        contains(other.min) && contains(other.max)
    }
}
