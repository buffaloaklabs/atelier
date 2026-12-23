import Foundation

/// What a hand-drawn closet starts with (decision 1436). Interpretations, not rule thresholds: no rule reads them.
extension Closet {
    /// 0.61 m, 2′ 0″: a reach-in closet's depth.
    public static let standardDepth = 0.61
    /// 0.114 m, 4½″: a 2×4 partition with drywall on both sides, between the room and the closet.
    public static let standardWallThickness = 0.114
    /// 0.3048 m, 1′ 0″: how much wider than its door a closet is.
    public static let standardExtraWidth = 0.3048
    /// 0.762 m, 2′ 6″: the width of a closet door added with its closet.
    public static let standardNewDoorWidth = 0.762
}

/// A closet as four lengths behind a door: what Add a Closet… and the closet editor show (decision 1436).
///
/// Nothing here checks that the closet spans its door or fits behind the wall: `Room.closetConflict(of:replacing:)` and
/// `Room.validated()` do.
public struct ClosetRectangle: Sendable, Equatable {
    /// 1 mm: how far a closet's corner may be from the rectangle's and the closet still be one.
    public static let squareTolerance = 0.001

    /// How far the closet runs past the door's left edge, seen from inside the room facing the wall. That is toward the
    /// wall's end, since walls run counterclockwise as seen from above.
    public var left: Double
    /// Along the wall.
    public var width: Double
    /// From the closet's front face to its back.
    public var depth: Double
    /// Between the room's wall line and the closet's front face.
    public var wall: Double

    public init(left: Double, width: Double, depth: Double, wall: Double) {
        self.left = left
        self.width = width
        self.depth = depth
        self.wall = wall
    }

    /// What a new closet starts as: `Closet.standardExtraWidth` wider than its door, the door centered,
    /// `Closet.standardDepth` deep behind a wall `Closet.standardWallThickness` thick.
    public static func standard(doorWidth: Double) -> ClosetRectangle {
        ClosetRectangle(
            left: Closet.standardExtraWidth / 2, width: doorWidth + Closet.standardExtraWidth,
            depth: Closet.standardDepth, wall: Closet.standardWallThickness)
    }

    /// The lengths of `closet` behind its first opening, whichever corner its outline starts at; `nil` unless it is a
    /// rectangle square to that opening's wall, within `squareTolerance`, and every opening it names is on that wall.
    public init?(_ closet: Closet, in room: Room) {
        let openings = closet.openingIDs.compactMap { room.opening($0) }
        guard let door = openings.first, openings.count == closet.openingIDs.count,
            openings.allSatisfy({ $0.wallID == door.wallID }), let wall = room.wall(door.wallID)
        else { return nil }
        let direction = wall.segment.direction
        let outward = -wall.inwardNormal
        // A vertex within the tolerance of an edge is no corner of its own.
        let polygon = closet.polygon.normalized(collinearTolerance: ClosetRectangle.squareTolerance)
        // Each corner as its distance along the wall and out from it.
        let corners = polygon.vertices.map {
            Vec2(x: ($0 - wall.start).dot(direction), z: ($0 - wall.start).dot(outward))
        }
        let bounds = Polygon(vertices: corners).boundingBox
        let square = [
            Vec2(x: bounds.min.x, z: bounds.min.z), Vec2(x: bounds.max.x, z: bounds.min.z),
            Vec2(x: bounds.max.x, z: bounds.max.z), Vec2(x: bounds.min.x, z: bounds.max.z),
        ]
        guard corners.count == 4, polygon.isSimple,
            square.allSatisfy({ corner in
                corners.contains { $0.distance(to: corner) <= ClosetRectangle.squareTolerance }
            })
        else { return nil }
        self.init(
            left: bounds.max.x - (door.offset + door.width), width: bounds.width, depth: bounds.depth,
            wall: bounds.min.z)
    }

    /// The four corners behind a door at `offset`, `doorWidth` wide, on the wall `wallID`, counterclockwise as seen
    /// from above; `nil` for an unknown wall.
    public func outline(onWall wallID: String, offset: Double, doorWidth: Double, in room: Room) -> [Vec2]? {
        guard let roomWall = room.wall(wallID) else { return nil }
        let direction = roomWall.segment.direction
        let outward = -roomWall.inwardNormal
        let end = offset + doorWidth + left
        let start = end - width
        let corner = { (along: Double, out: Double) in roomWall.start + direction * along + outward * out }
        return [corner(end, wall), corner(start, wall), corner(start, wall + depth), corner(end, wall + depth)]
    }

    /// The same behind an opening the room has; `nil` for an unknown one.
    public func outline(behind openingID: String, in room: Room) -> [Vec2]? {
        guard let opening = room.opening(openingID) else { return nil }
        return outline(onWall: opening.wallID, offset: opening.offset, doorWidth: opening.width, in: room)
    }
}
