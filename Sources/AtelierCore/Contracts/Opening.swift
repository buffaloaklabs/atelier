import Foundation

/// A door, window, passage or closet door in one wall.
public struct Opening: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case door
        case window
        case passage
        case closetDoor
    }

    public var id: String
    public var kind: Kind
    public var wallID: String
    /// Meters from the wall's `start` to the opening's near edge.
    public var offset: Double
    public var width: Double
    public var sillHeight: Double
    public var height: Double
    /// How a door moves. Capture never supplies it; the user annotates it.
    public var swing: DoorSwing?

    public init(
        id: String,
        kind: Kind,
        wallID: String,
        offset: Double,
        width: Double,
        sillHeight: Double,
        height: Double,
        swing: DoorSwing? = nil
    ) {
        self.id = id
        self.kind = kind
        self.wallID = wallID
        self.offset = offset
        self.width = width
        self.sillHeight = sillHeight
        self.height = height
        self.swing = swing
    }

    /// Whether this opening is a door or a closet door, the kinds that can carry a `swing`.
    public var isDoor: Bool {
        kind == .door || kind == .closetDoor
    }

    /// The opening's span along its wall, from the end nearer the wall's `start` to the far end.
    ///
    /// The room must be validated, so that `wallID` names one of its walls.
    public func segment(in room: Room) -> Segment {
        let wall = requireWall(in: room)
        let start = wall.segment.point(at: offset)
        return Segment(a: start, b: start + wall.segment.direction * width)
    }

    /// The unit normal of the opening's wall that points into the room.
    public func inwardNormal(in room: Room) -> Vec2 {
        requireWall(in: room).inwardNormal
    }

    /// The sectors a hinged, inward-swinging door sweeps across the floor, one per possible hinge.
    ///
    /// An annotated hinged inward door yields one sector hinged at the annotated end; a door without an annotation is
    /// treated as swinging inward from either hinge and yields both. Windows, passages, and doors that swing outward,
    /// slide, pocket or fold yield none.
    public func swingSectors(in room: Room) -> [Sector] {
        guard isDoor else { return [] }
        let hinges: [DoorSwing.Hinge]
        if let swing {
            guard swing.style == .hinged, swing.direction == .inward else { return [] }
            hinges = [swing.hinge]
        } else {
            hinges = [.nearStart, .nearEnd]
        }
        let span = segment(in: room)
        let inward = inwardNormal(in: room)
        return hinges.map { hinge in
            let hingePoint = hinge == .nearStart ? span.a : span.b
            let closedDirection = hinge == .nearStart ? span.direction : -span.direction
            // Rotating the closed leaf 90° toward the room: counterclockwise (positive) when that reaches `inward`.
            let sweep = closedDirection.rotated(byDegrees: 90).dot(inward) > 0 ? 90.0 : -90.0
            return Sector(
                center: hingePoint, radius: width, startDegrees: yawDegrees(of: closedDirection), sweepDegrees: sweep)
        }
    }

    /// The rectangle `depth` meters deep on the room side of the opening, across its full width. It is not clipped to
    /// the room outline.
    public func approachZone(in room: Room, depth: Double) -> ConvexShape {
        let span = segment(in: room)
        let inward = inwardNormal(in: room) * depth
        return ConvexShape(vertices: [span.a, span.b, span.b + inward, span.a + inward])
    }

    /// The point 0.3 m inside the room from the opening's center.
    public func interiorPoint(in room: Room) -> Vec2 {
        segment(in: room).midpoint + inwardNormal(in: room) * 0.3
    }

    private func requireWall(in room: Room) -> Wall {
        guard let wall = room.wall(wallID) else {
            preconditionFailure("Opening '\(id)' names unknown wall '\(wallID)'; validate the room first.")
        }
        return wall
    }
}

/// The yaw-convention angle of a direction: `Sector.direction(atDegrees:)` of the result is `direction`.
func yawDegrees(of direction: Vec2) -> Double {
    let degrees = atan2(direction.x, direction.z) * 180 / .pi
    return degrees < 0 ? degrees + 360 : degrees
}

/// How a door moves, as annotated by the user.
public struct DoorSwing: Codable, Sendable, Equatable {
    public enum Style: String, Codable, Sendable, CaseIterable {
        case hinged
        case sliding
        case pocket
        case bifold
    }

    /// Which end of the opening the hinge is on, relative to the wall's `start`.
    public enum Hinge: String, Codable, Sendable, CaseIterable {
        case nearStart
        case nearEnd
    }

    public enum Direction: String, Codable, Sendable, CaseIterable {
        case inward
        case outward
    }

    public var style: Style
    public var hinge: Hinge
    public var direction: Direction

    public init(style: Style, hinge: Hinge, direction: Direction) {
        self.style = style
        self.hinge = hinge
        self.direction = direction
    }
}
