import Foundation

/// How a piece is placed and graded: by what it rests on (decisions 1290 and 1292).
public enum PlacementClass: String, Codable, Sendable, CaseIterable {
    case floor
    case surface
    case wall
    case ceiling

    /// `.ceiling` for a `ceilingLight` whatever its mount, since it is registered from the floor point under it;
    /// else by `mount`.
    public init(item: PlacedItem) {
        if item.kind == .ceilingLight {
            self = .ceiling
            return
        }
        switch item.mount {
        case .floor: self = .floor
        case .surface: self = .surface
        case .wall: self = .wall
        }
    }
}

/// Where a piece is, or should be, in the room's frame: what a measurement gives and what the design asks for.
public struct PlacementPose: Codable, Sendable, Equatable {
    /// The footprint's center on the floor plane.
    public var center: Vec2
    /// Counterclockwise as seen from above, as `PlacedItem.yawDegrees`; nil when the method gives none (one pinch,
    /// a round piece).
    public var yawDegrees: Double?
    /// The piece's bottom above the floor, as `PlacedItem.elevation`; measured for wall pieces only.
    public var elevation: Double?
    /// The turn in the wall's plane, positive counterclockwise as seen facing the piece (not from above, as
    /// `yawDegrees` is); wall pieces only. The readout words a negative tilt as clockwise.
    public var tiltDegrees: Double?

    public init(center: Vec2, yawDegrees: Double? = nil, elevation: Double? = nil, tiltDegrees: Double? = nil) {
        self.center = center
        self.yawDegrees = yawDegrees
        self.elevation = elevation
        self.tiltDegrees = tiltDegrees
    }

    /// The design's pose: center, yaw, elevation, and tilt 0 (level) for a wall piece.
    public init(item: PlacedItem) {
        self.init(
            center: item.position,
            yawDegrees: item.yawDegrees,
            elevation: item.elevation,
            tiltDegrees: PlacementClass(item: item) == .wall ? 0 : nil
        )
    }

    /// Whether the center and every part present are finite.
    public var isFinite: Bool {
        center.isFinite && [yawDegrees, elevation, tiltDegrees].allSatisfy { $0?.isFinite ?? true }
    }

    /// The footprint at this pose; `fallbackYaw` when it has no yaw.
    public func box(size: ItemSize, fallbackYaw: Double) -> OrientedBox {
        OrientedBox(center: center, width: size.width, depth: size.depth, yawDegrees: yawDegrees ?? fallbackYaw)
    }
}

/// The turns under which a piece's outline looks the same, so a geometric reading cannot tell them apart.
public enum YawSymmetry: Sendable, Equatable {
    /// A front that a reading can tell.
    case none
    /// A rectangle: the same turned 180°.
    case halfTurn
    /// A square: the same turned 90°.
    case quarterTurn
    /// A round outline: the same at every turn, so there is no turn to grade.
    case any
}
