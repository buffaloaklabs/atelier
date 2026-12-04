import AtelierCore
import Foundation

/// The edit operations that take one layout to another, item by item, matched by ID: what the history records for an
/// undo, a redo or a repair.
///
/// First a `remove` for each item of `before` that `after` lacks or replaces, in `before`'s order. Then, for each item
/// of `after` in order, a `place` when it is new or differs in anything but `size`, `position`, `yawDegrees` and
/// `locked` (its `remove` is in the first group); otherwise `resize`, `move`, `rotate` and then `lock` or `unlock`,
/// each only when that field differs. Last, a `setProfile` when `provenance.profileID` differs (decision 285). Zones,
/// the style direction and the rest of the provenance are not compared, and equal layouts give `[]`.
///
/// The operations describe the change; they are not meant to be replayed through `EditApplier`, which would carry
/// riders with a moved support that the diff already moves on its own.
public enum LayoutDiff {
    public static func operations(from before: Layout, to after: Layout) -> [EditOperation] {
        var earlier: [String: PlacedItem] = [:]
        for item in before.items where earlier[item.id] == nil { earlier[item.id] = item }
        var later: [String: PlacedItem] = [:]
        for item in after.items where later[item.id] == nil { later[item.id] = item }

        var removals: [EditOperation] = []
        for item in before.items {
            guard let next = later[item.id] else {
                removals.append(.remove(itemID: item.id))
                continue
            }
            if !sameApartFromEdits(item, next) { removals.append(.remove(itemID: item.id)) }
        }

        var changes: [EditOperation] = []
        for item in after.items {
            guard let previous = earlier[item.id], sameApartFromEdits(previous, item) else {
                changes.append(.place(item: item))
                continue
            }
            if previous.size != item.size { changes.append(.resize(itemID: item.id, size: item.size)) }
            if previous.position != item.position { changes.append(.move(itemID: item.id, position: item.position)) }
            if previous.yawDegrees != item.yawDegrees {
                changes.append(.rotate(itemID: item.id, yawDegrees: item.yawDegrees))
            }
            if previous.locked != item.locked {
                changes.append(item.locked ? .lock(itemID: item.id) : .unlock(itemID: item.id))
            }
        }
        var style: [EditOperation] = []
        if before.provenance.profileID != after.provenance.profileID {
            style.append(.setProfile(profileID: after.provenance.profileID))
        }
        return removals + changes + style
    }

    /// Whether the two differ in nothing but what `resize`, `move`, `rotate`, `lock` and `unlock` change.
    private static func sameApartFromEdits(_ first: PlacedItem, _ second: PlacedItem) -> Bool {
        var second = second
        second.size = first.size
        second.position = first.position
        second.yawDegrees = first.yawDegrees
        second.locked = first.locked
        return first == second
    }
}
