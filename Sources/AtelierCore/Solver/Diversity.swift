import Foundation

/// Chooses the layouts a solver returns so that they differ from each other (`ARCHITECTURE.md`, "The search").
public enum Diversity {
    /// The weight of an anchor standing against a different wall, in meters of difference: 1.0. Source: the plan
    /// (Task 9).
    public static let anchorWallWeight = 1.0

    /// Up to `count` of `layouts`, which come best first: the first, then again and again the best remaining layout
    /// whose difference from every chosen one is at least `minimumDifference` (`difference(_:_:room:anchorIDs:)`).
    /// Fewer come back when the rest are too alike. Without `room`, anchors' walls are not compared.
    public static func choose(
        _ layouts: [ScoredLayout],
        count: Int,
        minimumDifference: Double,
        room: PreparedRoom? = nil,
        anchorIDs: Set<String> = []
    ) -> [ScoredLayout] {
        var chosen: [ScoredLayout] = []
        for candidate in layouts where chosen.count < count {
            let differs = chosen.allSatisfy { other in
                difference(candidate.layout, other.layout, room: room, anchorIDs: anchorIDs) >= minimumDifference
            }
            if differs { chosen.append(candidate) }
        }
        return chosen
    }

    /// How different two layouts are: the mean distance in meters between the centers of the items both hold with the
    /// same ID (locked items aside, since they never move), plus `anchorWallWeight` for each anchor in both that stands
    /// against a different wall, or against a wall in one and none in the other (`RoomDirections.isAgainst`, the first
    /// wall in room order it is against).
    public static func difference(
        _ first: Layout, _ second: Layout, room: PreparedRoom? = nil, anchorIDs: Set<String> = []
    ) -> Double {
        func walls(_ layout: Layout) -> [String: String?] {
            guard let room else { return [:] }
            var result: [String: String?] = [:]
            for item in layout.items where anchorIDs.contains(item.id) {
                result[item.id] = .some(Diversity.wall(of: item, in: room))
            }
            return result
        }
        return difference(first.items, second.items, walls: (walls(first), walls(second)))
    }

    /// `difference(_:_:room:anchorIDs:)` over two lists of items, where `walls` give, for each anchor of each list, the
    /// wall it stands against (`nil` for none); an item in neither is not compared by wall.
    static func difference(
        _ first: [PlacedItem], _ second: [PlacedItem], walls: ([String: String?], [String: String?])
    ) -> Double {
        var total = 0.0
        var matched = 0
        var wallTerm = 0.0
        for item in first where !item.locked {
            guard let other = second.first(where: { $0.id == item.id }), !other.locked else { continue }
            total += item.position.distance(to: other.position)
            matched += 1
            if let own = walls.0[item.id], let theirs = walls.1[item.id], own != theirs {
                wallTerm += anchorWallWeight
            }
        }
        return (matched > 0 ? total / Double(matched) : 0) + wallTerm
    }

    /// The indices of `candidates` (lists of items, best first) to keep, at most `limit`, in their original order:
    /// first each one `eligible` accepts that differs from every one kept by at least `minimumDifference`, in order,
    /// then the best of the rest. So a search keeps layouts that differ where it can, and fills up with the best.
    static func spread(
        _ candidates: [[PlacedItem]], limit: Int, minimumDifference: Double, room: PreparedRoom,
        anchorIDs: Set<String>, eligible: (Int) -> Bool = { _ in true }
    ) -> [Int] {
        var walls: [Int: [String: String?]] = [:]
        func wall(_ index: Int) -> [String: String?] {
            if let known = walls[index] { return known }
            var result: [String: String?] = [:]
            for item in candidates[index] where anchorIDs.contains(item.id) {
                result[item.id] = .some(Diversity.wall(of: item, in: room))
            }
            walls[index] = result
            return result
        }
        var chosen: [Int] = []
        for index in candidates.indices where chosen.count < limit && eligible(index) {
            let distinct = chosen.allSatisfy { other in
                difference(candidates[index], candidates[other], walls: (wall(index), wall(other)))
                    >= minimumDifference
            }
            if distinct { chosen.append(index) }
        }
        for index in candidates.indices where chosen.count < limit && !chosen.contains(index) {
            chosen.append(index)
        }
        return chosen.sorted()
    }

    /// The first wall, in room order, that `item` stands against; `nil` for none.
    static func wall(of item: PlacedItem, in room: PreparedRoom) -> String? {
        room.room.walls.first { RoomDirections.isAgainst(item, $0, constants: room.constants) }?.id
    }
}
