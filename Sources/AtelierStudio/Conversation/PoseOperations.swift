import AtelierCore
import Foundation

/// The moves and turns that take items from one layout's poses to another's, for a proposal that rearranges items
/// (decision 1206): a swap whose piece fits after repair moves others, another arrangement. Each operation is one
/// `EditApplier` applies, so the result goes through the validator like any edit.
public enum PoseOperations {
    /// Moves and turns taking `itemIDs` from `before`'s poses to `after`'s: supports before their riders, a `move` then a
    /// `rotate` only where that field differs; an item whose elevation or mount differs is a `remove` then a `place` of
    /// its `after` copy. The riders such a `remove` takes are placed again after it, supports first, as `after` has them
    /// or else as they stood, so none is lost; one among `itemIDs` then needs nothing more.
    ///
    /// Each item is compared with where the operations before it leave it, applied through `EditApplier`, so a rider a
    /// support's move carries to its place needs no move of its own. An ID missing from `after` makes no operation.
    /// `profile` is the one the operations will be applied under, whose yaws they may turn an item to.
    public static func operations(
        from before: Layout, to after: Layout, itemIDs: [String], room: PreparedRoom, profile: DesignProfile? = nil
    ) -> [EditOperation] {
        var operations: [EditOperation] = []
        var current = before
        for id in supportsFirst(itemIDs, in: before, tolerance: room.constants.restingTolerance) {
            guard let target = after.item(id), let original = before.item(id) else { continue }
            var added: [EditOperation] = []
            if let now = current.item(id) {
                if abs(original.elevation - target.elevation) > 1e-9 || original.mount != target.mount {
                    // `remove` takes the item's riders with it: each is placed again, supports first, as `after` has
                    // it, else as it stood, so none is lost and a support is placed before what rides on it. A rider
                    // among `itemIDs` is then already where it should stand when its own turn comes.
                    let tolerance = room.constants.restingTolerance
                    let carried = supportsFirst(
                        Resting.riders(of: id, in: current, tolerance: tolerance), in: current, tolerance: tolerance
                    )
                    .compactMap { after.item($0) ?? current.item($0) }
                    added = [.remove(itemID: id), .place(item: target)] + carried.map { .place(item: $0) }
                } else {
                    if now.position.distance(to: target.position) > 1e-9 {
                        added.append(.move(itemID: id, position: target.position))
                    }
                    if DirectEdits.turn(from: now.yawDegrees, to: target.yawDegrees) > 1e-9 {
                        added.append(.rotate(itemID: id, yawDegrees: target.yawDegrees))
                    }
                }
            } else {
                added = [.place(item: target)]
            }
            guard !added.isEmpty else { continue }
            operations += added
            if let next = EditApplier.apply(
                operations, to: before, in: room, profile: profile, placesInClosets: true
            ).layout {
                current = next
            }
        }
        return operations
    }

    /// Whether each of `itemIDs` stands in `applied` within 1 mm and 0.1° of `target`: its position, elevation and yaw.
    public static func matches(_ applied: Layout, _ target: Layout, itemIDs: [String]) -> Bool {
        itemIDs.allSatisfy { id in
            guard let a = applied.item(id), let b = target.item(id) else { return false }
            return a.position.distance(to: b.position) <= 0.001 + 1e-12
                && abs(a.elevation - b.elevation) <= 0.001 + 1e-12
                && DirectEdits.turn(from: a.yawDegrees, to: b.yawDegrees) <= 0.1 + 1e-12
        }
    }

    /// `itemIDs` ordered by how many supports each stands on in `layout`, fewest first, keeping their order otherwise.
    private static func supportsFirst(_ itemIDs: [String], in layout: Layout, tolerance: Double) -> [String] {
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        func depth(_ id: String) -> Int {
            var count = 0
            var seen: Set<String> = [id]
            var support = supports[id]
            while let next = support, seen.insert(next).inserted {
                count += 1
                support = supports[next]
            }
            return count
        }
        return itemIDs.enumerated()
            .sorted { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }
            .map(\.element)
    }
}
