import AtelierCore
import Foundation

extension RoomUpdateReview {
    /// Whether updating would change nothing and the review has nothing to ask, so a turn through a plan's rooms passes
    /// the room over (decision 2091). Read from the whole review with every default choice, its layouts checked. Anything
    /// in doubt is a change: a difference over a millimeter in any number of the room, an object or closet of the plan
    /// that is not in the room, a layout the update would copy or could not, a piece for the catalog, a value MagicPlan
    /// has measured since, and a room matched by its floor and name, which the update ties to MagicPlan's ID.
    public var changesNothing: Bool {
        guard !isRereading, plan.match.how != .importRecord, canApply, plan.walls.isEmpty, plan.openings.isEmpty,
            plan.ceiling == nil,
            plan.openingAgreement.disagree == 0, plan.conflicts.isEmpty, plan.closetConflicts.isEmpty,
            plan.dropped.isEmpty, plan.finishesDropped.isEmpty, plan.floorChange == nil, plan.floorConflict == nil,
            plan.closetNotes.isEmpty, !plan.leavesNoWayIn, furniture.additions.isEmpty
        else { return false }
        let closetsStay = plan.closets.allSatisfy { if case .unchanged = $0 { true } else { false } }
        let featuresStay = plan.parts.allSatisfy { part in
            part.features.allSatisfy { outcome in
                switch outcome {
                // Where one the plan has was moved or resized, the rooms differ below.
                case .onlyInDrawingRoom, .keptAsYours, .moved: true
                case .added, .notBroughtIn, .removed, .keptThoughGone, .keptUnread, .leftThoughGone, .perhapsRedrawn,
                    .keptUnplaced, .goneButYours, .keptAmbiguous:
                    false
                }
            }
        }
        let layoutsStay =
            layouts.count == variantNames.count
            && layouts.allSatisfy { outcome in
                switch outcome.fate {
                case .kept, .alreadyInvalid, .alreadyUnreadable: outcome.changes.isEmpty
                case .saved, .rejected, .willNotOpen: false
                }
            }
        return closetsStay && featuresStay && layoutsStay && unmeasuredBefore == Self.ownValues(plan.unconfirmed)
            && Self.isSame(plan.before, plan.room)
    }

    /// The values still to measure but the closets' ceilings, which are kept with the closets' own records.
    static func ownValues(_ values: [UnconfirmedValue]) -> Set<UnconfirmedValue> {
        Set(values.filter { if case .closetCeiling = $0 { false } else { true } })
    }

    /// Whether two rooms are the same but for where and when they were captured, every number within a millimeter.
    static func isSame(_ old: Room, _ new: Room) -> Bool {
        var new = new
        new.provenance = old.provenance
        guard let first = try? JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(old)),
            let second = try? JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(new))
        else { return false }
        return isSame(json: first, second)
    }

    private static func isSame(json first: Any, _ second: Any) -> Bool {
        switch (first, second) {
        case (let first as [String: Any], let second as [String: Any]):
            first.count == second.count
                && first.allSatisfy { key, value in second[key].map { isSame(json: value, $0) } ?? false }
        case (let first as [Any], let second as [Any]):
            first.count == second.count && zip(first, second).allSatisfy { isSame(json: $0, $1) }
        case (let first as NSNumber, let second as NSNumber):
            abs(first.doubleValue - second.doubleValue) <= RoomUpdatePlan.sameValue
        case (let first as String, let second as String): first == second
        default: first is NSNull && second is NSNull
        }
    }
}
