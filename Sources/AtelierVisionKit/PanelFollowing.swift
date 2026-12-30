import AtelierCore
import Foundation
import simd

/// Where the owner's head is in the world, and where it faces on the floor.
public struct HeadPose: Sendable, Equatable {
    public var position: SIMD3<Double>
    /// A unit vector; see `AnchorPose.facing(device:)`.
    public var facing: Vec2

    public init(position: SIMD3<Double>, facing: Vec2) {
        self.position = position
        self.facing = facing
    }

    var floorPoint: Vec2 { Vec2(x: position.x, z: position.z) }
}

/// Where the room's panel stands in the world (decision 2106). It opens in view, once the owner is seen (decision 2122),
/// stays put while the owner is near, moves with its
/// handle, and comes to the owner once they have walked off and stopped, so it is never left across the room. It comes
/// back on the side, at the distance and at the height the owner last gave it.
public struct PanelFollowing: Sendable, Equatable {
    /// How far the owner walks, and how far away the panel must then be, before it comes along, in meters.
    public static let followDistance = 1.5
    /// The owner has stopped when their head stays within `stillRadius` meters for `stillTime` seconds.
    public static let stillRadius = 0.15
    public static let stillTime = 0.5
    /// How near and how far from the owner it comes to stand, in meters, wherever it was dragged to.
    public static let distanceRange = 0.5...1.2
    /// How far to either side of where the owner faces it comes to stand, in degrees, so it never arrives behind them.
    public static let maximumTurn = 60.0
    /// How far above or below the owner's eyes it comes to stand, in meters.
    public static let riseRange = -0.8...0.4

    /// The panel's middle, in the world.
    public private(set) var position: SIMD3<Double>
    public private(set) var isDragged = false
    private var hasBeenDragged = false
    /// Where it comes to stand from the owner: a little to the right, so what they face stays in view, and below
    /// their eyes.
    private var distance = 0.9
    /// Counterclockwise as seen from above, so to the right is negative.
    private var turnDegrees = -30.0
    private var rise = -0.25
    /// Where the owner stood when the panel was last put where it is.
    private var placedFrom: Vec2?
    /// Where the owner's head has stayed near, and since when.
    private var rest: Rest?

    private struct Rest: Sendable, Equatable {
        var position: SIMD3<Double>
        var since: Date
    }

    public init(position: SIMD3<Double>) {
        self.position = position
    }

    /// The owner's head is at `head`. Returns whether the panel moved to them; it never does while it is dragged or
    /// while `isHeld`, when the owner is busy with what it would come in front of.
    public mutating func saw(_ head: HeadPose, isHeld: Bool = false, at date: Date) -> Bool {
        if let rest, simd_distance(rest.position, head.position) <= Self.stillRadius {
            // Still near where it was.
        } else {
            rest = Rest(position: head.position, since: date)
        }
        guard !isDragged, !isHeld else { return false }
        guard let placedFrom else {
            // Seen for the first time: where the panel opened was a guess, unless the owner has put it somewhere.
            guard !hasBeenDragged else {
                self.placedFrom = head.floorPoint
                return false
            }
            come(to: head)
            return true
        }
        guard let rest, date.timeIntervalSince(rest.since) >= Self.stillTime,
            (head.floorPoint - placedFrom).length > Self.followDistance,
            (head.floorPoint - floorPoint).length > Self.followDistance
        else { return false }
        come(to: head)
        return true
    }

    private mutating func come(to head: HeadPose) {
        let spot = head.floorPoint + head.facing.rotated(byDegrees: turnDegrees) * distance
        position = SIMD3(spot.x, head.position.y + rise, spot.z)
        placedFrom = head.floorPoint
    }

    /// The owner drags the panel's middle to `position`.
    public mutating func dragged(to position: SIMD3<Double>) {
        isDragged = true
        hasBeenDragged = true
        self.position = position
    }

    /// The owner let go: the panel stays there, and where it stands from them is where it comes to stand next.
    public mutating func dropped(from head: HeadPose?) {
        isDragged = false
        guard let head else { return }
        placedFrom = head.floorPoint
        let offset = floorPoint - head.floorPoint
        distance = Self.clamp(offset.length, Self.distanceRange)
        rise = Self.clamp(position.y - head.position.y, Self.riseRange)
        guard offset.length > 1e-6 else { return }
        var turn = (atan2(offset.x, offset.z) - atan2(head.facing.x, head.facing.z)) * 180 / .pi
        if turn > 180 { turn -= 360 }
        if turn <= -180 { turn += 360 }
        turnDegrees = Self.clamp(turn, -Self.maximumTurn...Self.maximumTurn)
    }

    /// The turn about +y that has the panel, whose front is +z, face the owner, in radians; `nil` when they stand in it.
    public func yaw(toward head: HeadPose) -> Double? {
        let offset = head.floorPoint - floorPoint
        guard offset.length > 1e-6 else { return nil }
        return atan2(offset.x, offset.z)
    }

    private var floorPoint: Vec2 { Vec2(x: position.x, z: position.z) }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
