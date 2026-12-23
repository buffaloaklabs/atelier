import AtelierCore
import Foundation

/// The openings the owner added by hand, put on the updated room before its closets (decision 1459). MagicPlan does not
/// know them, so no plan matches them.
struct HandAddedOpenings {
    /// The updated room with those kept, each under its own ID and otherwise as the owner has it.
    var room: Room
    var kept: [String]
    /// Those with no place on the updated room, and why.
    var removed: [(openingID: String, why: String)]

    /// Whether MagicPlan never had `opening`: it is `annotated`, has no uid, and `previous`, MagicPlan's room at the last
    /// import, shows it did not come from there. Being annotated without a uid is not enough, since answering how a door
    /// of a room imported before uids moves leaves it so. With no previous import nothing is certain, so it is false.
    static func isHandAdded(_ opening: Opening, previous: PreviousImport?) -> Bool {
        guard opening.origin == .annotated, opening.sourceUID == nil, let previous else { return false }
        if previous.sharesIDs { return previous.room.opening(opening.id) == nil }
        // An update gives each opening it matches the plan's uid, so one still without a uid did not come from it.
        return previous.room.openings.allSatisfy { $0.sourceUID != nil }
    }

    /// Puts each hand-added opening of `old` that `correspondence` matched to nothing on `room`, the updated room with its
    /// own openings settled: on the wall that corresponds to its own, its center where it was, when it fits there and
    /// overlaps no other opening.
    static func keep(
        of old: Room, on room: Room, correspondence: RoomCorrespondence, previous: PreviousImport?
    ) -> HandAddedOpenings {
        var result = HandAddedOpenings(room: room, kept: [], removed: [])
        for id in correspondence.removedOpenings {
            guard let opening = old.opening(id), isHandAdded(opening, previous: previous) else { continue }
            switch place(opening, of: old, on: result.room, correspondence: correspondence) {
            case .success(let placed):
                result.room.openings.append(placed)
                result.kept.append(id)
            case .failure(let refusal):
                result.removed.append((id, refusal.why))
            }
        }
        return result
    }

    private struct Refusal: Error { var why: String }

    private static func place(
        _ opening: Opening, of old: Room, on room: Room, correspondence: RoomCorrespondence
    ) -> Result<Opening, Refusal> {
        let center = opening.offset + opening.width / 2
        guard let projected = correspondence.project(wallID: opening.wallID, offset: center, in: old),
            let wall = room.wall(projected.wallID)
        else { return .failure(Refusal(why: "its wall, \(opening.wallID), is gone")) }
        var placed = opening
        placed.wallID = wall.id
        let offset = projected.offset - opening.width / 2
        // On a wall that did not change, the number the owner gave rather than the projection's rounding.
        placed.offset = abs(offset - opening.offset) <= 1e-9 ? opening.offset : offset
        let last = wall.length - opening.width
        guard last >= -1e-6, placed.offset >= -RoomUpdatePlan.unchanged,
            placed.offset <= last + RoomUpdatePlan.unchanged
        else { return .failure(Refusal(why: "it no longer fits on \(wall.id)")) }
        if placed.offset > last + 1e-6 { placed.offset = last }
        placed.offset = max(placed.offset, 0)
        guard opening.sillHeight + opening.height <= room.ceilingHeight + 1e-6 else {
            return .failure(Refusal(why: "its top is above the new ceiling"))
        }
        let end = placed.offset + placed.width
        if let other = room.openings.first(where: {
            $0.wallID == wall.id && $0.offset < end - 1e-6 && placed.offset < $0.offset + $0.width - 1e-6
        }) {
            return .failure(Refusal(why: "\(other.id) is there now"))
        }
        return .success(placed)
    }
}
