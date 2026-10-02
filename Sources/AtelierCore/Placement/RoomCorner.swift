import Foundation

/// A corner of the room an item can stand in: an outline vertex where two walls meet at an interior angle under 180°.
///
/// Walls run counterclockwise from above, so `incoming` ends at `vertex` and `outgoing` starts there. A vertex whose
/// interior angle is 180° or more (the inner corner of an L-shaped room) is not a corner anything stands in.
public struct RoomCorner: Sendable, Equatable {
    public var vertex: Vec2
    public var incoming: Wall
    public var outgoing: Wall

    /// The interior angle in degrees, in (0, 180).
    public var interiorAngle: Double {
        let back = (incoming.start - incoming.end).normalized
        let ahead = (outgoing.end - outgoing.start).normalized
        return acos(min(max(back.dot(ahead), -1), 1)) * 180 / .pi
    }

    /// Every corner of a validated room, in wall order: each wall's end where the next wall starts, when the turn is
    /// counterclockwise as seen from above (a negative cross product) and so the interior angle is under 180°.
    public static func convex(in room: Room) -> [RoomCorner] {
        let walls = room.walls
        guard walls.count >= 3 else { return [] }
        return walls.indices.compactMap { index in
            let incoming = walls[index]
            let outgoing = walls[(index + 1) % walls.count]
            guard incoming.end.distance(to: outgoing.start) <= 1e-6 else { return nil }
            let turn = incoming.segment.direction.cross(outgoing.segment.direction)
            guard turn < -1e-9 else { return nil }
            return RoomCorner(vertex: incoming.end, incoming: incoming, outgoing: outgoing)
        }
    }

    /// The corner the two walls named by `wallIDs` make, in either order, or `nil` when they are not two adjacent walls
    /// meeting at an interior angle under 180°.
    public static func named(_ wallIDs: [String], in room: Room) -> RoomCorner? {
        guard wallIDs.count == 2 else { return nil }
        return convex(in: room).first { Set([$0.incoming.id, $0.outgoing.id]) == Set(wallIDs) }
    }
}
