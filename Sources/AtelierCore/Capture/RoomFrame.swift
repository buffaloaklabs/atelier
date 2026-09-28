import Foundation

/// A point in three dimensions, in meters: right-handed, Y up.
public typealias Point3 = (x: Double, y: Double, z: Double)

/// The frame an extracted room is expressed in, placed within the capture's world frame.
///
/// A capture's world frame is arbitrary: the same room captured twice can be rotated by any angle and offset by tens of
/// meters. `choose(outlineInWorld:floorY:)` picks a frame from the room's own shape, so the same room gives the same
/// room-space outline under any rigid motion. Room coordinates map to world coordinates by a rotation about +Y and a
/// translation, with no mirroring: both frames are right-handed with Y up.
public struct RoomFrame: Sendable, Equatable {
    /// How far room +x is turned from world +x, counterclockwise as seen from above.
    public var yawDegrees: Double
    /// The world (x, z) of the room's origin.
    public var origin: Vec2
    /// The world y of the room's floor.
    public var floorY: Double

    public init(yawDegrees: Double, origin: Vec2, floorY: Double) {
        self.yawDegrees = yawDegrees
        self.origin = origin
        self.floorY = floorY
    }

    /// The frame for a room whose outline, on the world floor plane, is `outlineInWorld` (either winding).
    ///
    /// Room +x runs along the longest wall, in that wall's direction once the outline runs counterclockwise as seen
    /// from above; the origin is the minimum corner of the outline's bounding box in that rotation, so every room
    /// coordinate is zero or more. When several walls tie for longest (within 1 µm), the one giving the smallest room
    /// outline in lexicographic order wins, which keeps the choice independent of the world frame.
    public static func choose(outlineInWorld: [Vec2], floorY: Double) -> RoomFrame {
        let polygon = Polygon(vertices: outlineInWorld).normalized()
        let edges = polygon.edges.filter { $0.length > 0 }
        guard let longest = edges.map(\.length).max() else {
            return RoomFrame(yawDegrees: 0, origin: outlineInWorld.first ?? .zero, floorY: floorY)
        }
        var best: (frame: RoomFrame, key: [Double])?
        for edge in edges where edge.length >= longest - 1e-6 {
            let direction = edge.direction
            let yaw = atan2(-direction.z, direction.x) * 180 / .pi
            let turned = polygon.vertices.map { $0.rotated(byDegrees: -yaw) }
            let minimum = Vec2(x: turned.map(\.x).min() ?? 0, z: turned.map(\.z).min() ?? 0)
            let frame = RoomFrame(yawDegrees: yaw, origin: minimum.rotated(byDegrees: yaw), floorY: floorY)
            let key = frame.roomOutline(fromWorld: polygon.vertices).outline.flatMap {
                [($0.x * 1e6).rounded(), ($0.z * 1e6).rounded()]
            }
            if let current = best, !key.lexicographicallyPrecedes(current.key) { continue }
            best = (frame, key)
        }
        return best?.frame ?? RoomFrame(yawDegrees: 0, origin: .zero, floorY: floorY)
    }

    /// `outline` (world floor-plane points, either winding) in room coordinates, counterclockwise as seen from above
    /// and starting at the vertex nearest the room origin. `order[i]` is the index in `outline` of room vertex `i`.
    public func roomOutline(fromWorld outline: [Vec2]) -> (outline: [Vec2], order: [Int]) {
        let points = outline.map(toRoom)
        guard !points.isEmpty else { return ([], []) }
        var order = Array(points.indices)
        if shoelaceSum(points) > 0 {
            order = [0] + order.dropFirst().reversed()
        }
        // Nearest the origin; ties (within 1 nm) go to the smaller z, then the smaller x.
        let start = order.indices.min { lhs, rhs in
            let a = points[order[lhs]]
            let b = points[order[rhs]]
            if abs(a.length - b.length) > 1e-9 { return a.length < b.length }
            if abs(a.z - b.z) > 1e-9 { return a.z < b.z }
            return a.x < b.x
        }!
        order = Array(order[start...] + order[..<start])
        return (order.map { points[$0] }, order)
    }

    /// A world floor-plane point in room coordinates.
    public func toRoom(_ world: Vec2) -> Vec2 {
        (world - origin).rotated(byDegrees: -yawDegrees)
    }

    /// A room floor-plane point in world coordinates.
    public func toWorld(_ room: Vec2) -> Vec2 {
        origin + room.rotated(byDegrees: yawDegrees)
    }

    /// A world direction on the floor plane, turned into room coordinates.
    public func directionToRoom(_ world: Vec2) -> Vec2 {
        world.rotated(byDegrees: -yawDegrees)
    }

    public func toRoom(_ world: Point3) -> Point3 {
        let plan = toRoom(Vec2(x: world.x, z: world.z))
        return (plan.x, world.y - floorY, plan.z)
    }

    public func toWorld(_ room: Point3) -> Point3 {
        let plan = toWorld(Vec2(x: room.x, z: room.z))
        return (plan.x, room.y + floorY, plan.z)
    }

    /// The sixteen values, column-major, of the 4 × 4 matrix that maps room coordinates to world coordinates.
    public var worldFromRoom: [Double] {
        let xAxis = Vec2(x: 1, z: 0).rotated(byDegrees: yawDegrees)
        let zAxis = Vec2(x: 0, z: 1).rotated(byDegrees: yawDegrees)
        return [
            xAxis.x, 0, xAxis.z, 0,
            0, 1, 0, 0,
            zAxis.x, 0, zAxis.z, 0,
            origin.x, floorY, origin.z, 1,
        ]
    }
}
