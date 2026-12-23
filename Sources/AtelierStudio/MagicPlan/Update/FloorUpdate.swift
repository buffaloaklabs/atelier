import AtelierCore
import Foundation

/// A room's floor in a room update, settled apart from its walls (decision 1388): both a person's own floor and
/// another floor type in MagicPlan.
public struct FloorConflict: Sendable, Equatable {
    /// The owner's floor.
    public var old: SurfaceFinish
    /// MagicPlan's.
    public var new: SurfaceFinish
    /// Whether the owner's is kept, by the owner's choice or by default.
    public var keepsOld: Bool

    /// The owner's own floor stays unless they choose MagicPlan's, even when MagicPlan changed its own; a number does
    /// not (decision 1052).
    public static let keepsOldByDefault = true
}

/// MagicPlan's floor taken in a room update: `old` is the floor the room had, `nil` for none.
public struct FloorChange: Sendable, Equatable {
    public var old: SurfaceFinish?
    public var new: SurfaceFinish
}

enum FloorUpdate {
    struct Settled: Equatable {
        /// The updated room's floor.
        var floor: SurfaceFinish?
        var change: FloorChange?
        var conflict: FloorConflict?
    }

    /// The updated room's floor from `old`, the house room's, `new`, the newer plan's, and `was`, MagicPlan's at the
    /// newest earlier import that gave one, `nil` when none did. A plan with no floor type says nothing of the floor. MagicPlan's floor
    /// goes where the room's is still MagicPlan's, and where the room has none unless the owner cleared the same one. A
    /// person's floor stays without a question when it is of the same kind or MagicPlan did not change its own; any other
    /// is a conflict, settled by `keepOld`, else the owner's.
    static func settle(
        old: SurfaceFinish?, new: SurfaceFinish?, was: SurfaceFinish?, keepOld: Bool?
    ) -> Settled {
        guard let new else { return Settled(floor: old) }
        let isUnchangedInPlan = was.map { isSame($0, new) } ?? false
        guard let old else {
            return isUnchangedInPlan ? Settled() : Settled(floor: new, change: FloorChange(old: nil, new: new))
        }
        if FinishText.magicPlanWord(old) != nil {
            return isSame(old, new)
                ? Settled(floor: old) : Settled(floor: new, change: FloorChange(old: old, new: new))
        }
        if isUnchangedInPlan || isAlike(old, new) { return Settled(floor: old) }
        let keepsOld = keepOld ?? FloorConflict.keepsOldByDefault
        return Settled(
            floor: keepsOld ? old : new, change: keepsOld ? nil : FloorChange(old: old, new: new),
            conflict: FloorConflict(old: old, new: new, keepsOld: keepsOld))
    }

    /// Whether two of MagicPlan's floors are one: the same kind from the same word, whatever its case.
    private static func isSame(_ one: SurfaceFinish, _ other: SurfaceFinish) -> Bool {
        guard let word = FinishText.magicPlanWord(one), let otherWord = FinishText.magicPlanWord(other) else {
            return one == other
        }
        return one.kind == other.kind && word.caseInsensitiveCompare(otherWord) == .orderedSame
    }

    /// Whether a person's floor already is what MagicPlan's says: the same kind, and for `other` the same name.
    private static func isAlike(_ owners: SurfaceFinish, _ magicPlans: SurfaceFinish) -> Bool {
        guard owners.kind == magicPlans.kind else { return false }
        guard owners.kind == .other else { return true }
        guard let name = owners.name, let word = magicPlans.name else { return false }
        return name.caseInsensitiveCompare(word) == .orderedSame
    }
}
