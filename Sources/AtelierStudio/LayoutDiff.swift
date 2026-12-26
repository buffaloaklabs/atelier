import AtelierCore
import Foundation

/// The edit operations that take one layout to another, item by item, matched by ID: what the history records for an
/// undo, a redo or a repair.
///
/// First a `remove` for each item of `before` that `after` lacks or replaces, in `before`'s order. Then, for each item
/// of `after` in order, a `place` when it is new or differs in anything but `size`, `position`, `yawDegrees`, `locked`,
/// `seatHeight` and `pieceID` (and `elevation`, when `pieceID` differs, since a piece keeps a ceiling light's top and a
/// wall item's center) (its `remove` is in the first group); otherwise a `setPiece` carrying the item's new size and
/// kind when it names another piece (decision 306), or, when it names none any more, `setPiece` with `nil` and a
/// `resize` when the size differs too, else a `resize` when the size differs; then a `setSeatHeight` when `seatHeight`
/// differs (decision 1872), `move`, `rotate` and `lock` or `unlock`, each only
/// when that field differs. A rider lifted by its support's new piece differs in `elevation`, so it is removed and
/// placed again. Then a `setProfile` when `provenance.profileID` differs (decision 285), a `setSurfaces` when
/// `proposedSurfaces` differs (decision 766), a `setCoverings` when `proposedCoverings` differs (decision 883), a
/// `setZonePurpose` for each zone of `after`, in order, whose purpose differs from the zone of that ID in `before`
/// (decision 1201), and last a `restoreFinding` for each ignored finding `after` lacks, then an `ignoreFinding` for
/// each of `after`'s that `before` lacks or holds differently, in `after`'s order (decision 1404). A zone added, removed
/// or changed in anything but its purpose, the style direction and the rest of the provenance are not compared, and
/// equal layouts give `[]`.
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
            if previous.pieceID != item.pieceID, let pieceID = item.pieceID {
                let piece = PieceAssignment(pieceID: pieceID, kind: item.kind, size: item.size)
                changes.append(.setPiece(itemID: item.id, piece: piece))
            } else {
                if previous.pieceID != item.pieceID { changes.append(.setPiece(itemID: item.id, piece: nil)) }
                if previous.size != item.size { changes.append(.resize(itemID: item.id, size: item.size)) }
            }
            if previous.seatHeight != item.seatHeight {
                changes.append(.setSeatHeight(itemID: item.id, height: item.seatHeight))
            }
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
        if before.proposedSurfaces != after.proposedSurfaces {
            style.append(.setSurfaces(after.proposedSurfaces))
        }
        if before.proposedCoverings != after.proposedCoverings {
            style.append(.setCoverings(after.proposedCoverings))
        }
        var earlierZones: [String: Zone] = [:]
        for zone in before.zones where earlierZones[zone.id] == nil { earlierZones[zone.id] = zone }
        for zone in after.zones {
            guard let previous = earlierZones[zone.id], previous.purpose != zone.purpose else { continue }
            style.append(.setZonePurpose(zoneID: zone.id, purpose: zone.purpose))
        }
        return removals + changes + style + ignoreOperations(from: before, to: after)
    }

    /// The restores, in `before`'s order, then the ignores new or changed, in `after`'s, matched by identity.
    private static func ignoreOperations(from before: Layout, to after: Layout) -> [EditOperation] {
        let earlier = before.ignoredFindings ?? []
        let later = after.ignoredFindings ?? []
        let kept = Set(later.map(\.identity))
        return earlier.filter { !kept.contains($0.identity) }.map { .restoreFinding($0.identity) }
            + later.filter { !earlier.contains($0) }.map { .ignoreFinding($0) }
    }

    /// Whether the two differ in nothing but what `resize`, `move`, `rotate`, `lock`, `unlock`, `setSeatHeight` and
    /// `setPiece` change.
    private static func sameApartFromEdits(_ first: PlacedItem, _ second: PlacedItem) -> Bool {
        var second = second
        if first.pieceID != second.pieceID { second.elevation = first.elevation }
        second.pieceID = first.pieceID
        second.size = first.size
        second.position = first.position
        second.yawDegrees = first.yawDegrees
        second.locked = first.locked
        second.seatHeight = first.seatHeight
        return first == second
    }
}
