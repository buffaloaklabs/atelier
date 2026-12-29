import AtelierCore
import Foundation

/// Where the walls and openings of an update are on the plan, for its review: an ID alone does not say which wall is
/// meant, and one taken out is not on the updated plan at all (decision 2062).
extension RoomUpdateText {
    /// Under the review's sections.
    public static let keeps =
        "This can't be undone. A copy of the earlier room is kept in the room's folder, and repaired layouts are saved "
        + "beside the old ones."

    /// Over the plan behind the review.
    public static let updatedPlan = "As updated"
    public static let changedHere = "Changed by this update"

    /// "wall-2, at the top, 12′ 4″ long"; the ID alone for a wall `room` does not have.
    static func named(wall id: String, in room: Room) -> String {
        guard let wall = room.wall(id) else { return id }
        return "\(id), at the \(side(of: wall)), \(Length.feetAndInches(wall.length)) long"
    }

    /// "door-1, on the right wall"; the ID alone for an opening `room` does not have.
    static func named(opening id: String, in room: Room) -> String {
        guard let wall = room.opening(id).flatMap({ room.wall($0.wallID) }) else { return id }
        return "\(id), on the \(side(of: wall)) wall"
    }

    /// The side of the plan as drawn that `wall` is on, by the way it faces out of the room: +x is right and +z down.
    static func side(of wall: Wall) -> String {
        let outward = wall.inwardNormal * -1
        let degrees = Angle.normalized(atan2(outward.x, outward.z) * 180 / .pi)
        let sides = ["bottom", "bottom right", "right", "top right", "top", "top left", "left", "bottom left"]
        return sides[Int((degrees / 45).rounded()) % 8]
    }

    /// The walls and openings of the updated room that the update moved, added or changed, to mark on its plan.
    public static func changedOnPlan(_ plan: RoomUpdatePlan) -> Set<String> {
        var ids: Set<String> = []
        for change in plan.walls {
            switch change {
            case .moved(let id, _), .added(let id), .merged(_, let id): ids.insert(id)
            case .split(_, let into): ids.formUnion(into)
            case .removed: break
            }
        }
        for change in plan.openings {
            switch change {
            case .moved(let id, _), .resized(let id, _, _), .added(let id, _, _), .cut(let id, _, _),
                .kindChanged(let id, _, _):
                ids.insert(id)
            case .removed: break
            }
        }
        return ids
    }
}
