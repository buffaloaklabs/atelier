import AtelierCore
import Foundation

// MARK: - The Closets section (decisions 1457 to 1461)

extension RoomUpdateText {
    /// The label of the section on the room's closets and those new in the plan.
    public static let closetsLabel = "Closets"

    /// What the update does to each closet: those it leaves alone on one line, then the others in the plan's order, the
    /// shapes and ceilings both sides changed, and whether the room is left without a way in. "none" for a room with no
    /// closet from a plan that offers none.
    public static func closets(_ review: RoomUpdateReview) -> [String] {
        let plan = review.plan
        let shapeConflicts = closetShapeConflicts(plan).map { conflict in
            // Nothing is kept of a closet with no place.
            shape(of: conflict, in: plan)
                + (plan.blockedClosets.contains(conflict.closetID) ? "" : kept(owners: conflict.keepsOld))
        }
        let parts =
            unchangedClosets(plan) + plan.closets.flatMap { closetLines($0, in: review) } + shapeConflicts
            + closetCeilingConflicts(plan).map { self.conflict($0, in: plan) } + noWayIn(plan)
        return parts.isEmpty ? ["none"] : parts
    }

    /// The lines of `closets(_:)` the sheet prints beside its boxes and pickers: what `newClosetLabel`,
    /// `closetRemovalLabel` and the conflicts do not say. Why a closet stops the update is here (`whyUpdateIsOff`),
    /// since its box only offers to remove it, and so are why a new closet starts unchecked, without the size its box
    /// has, and what becomes of one gone from the plan that the owner keeps. A size or ceiling a picker shows is not
    /// repeated, and a move is said only when the picker does not state it.
    public static func closetsWithoutControls(_ review: RoomUpdateReview) -> [String] {
        let plan = review.plan
        guard !plan.closets.isEmpty else { return closets(review) }
        let lines = plan.closets.flatMap { outcome -> [String] in
            switch outcome {
            case .added, .offered(_, reason: nil), .removed: []
            // Its box says why it stays.
            case .leftThoughGone(let id, canRemove: true) where !isKeptAsTheOwners(id, in: plan):
                doorLines(id, in: plan)
            case .offered(let index, let reason?):
                ["\(plan.closetProposals[index]?.name ?? newClosetLabel(index, in: plan)): \(whyUnchecked(reason))"]
            case .unchanged, .changed, .movedWithDoor, .kept, .dropped, .blocked, .offered, .refused, .leftThoughGone:
                closetLines(outcome, in: review, besidePickers: true)
            }
        }
        return unchangedClosets(plan) + lines + noWayIn(plan)
    }

    /// The new closets the owner may add or leave out, in the plan's order, each with whether it is added: a box each.
    public static func newClosets(_ plan: RoomUpdatePlan) -> [(foundIndex: Int, isAdded: Bool)] {
        plan.closets.compactMap { outcome in
            switch outcome {
            case .added(_, let index): (index, true)
            case .offered(let index, _): (index, false)
            case .unchanged, .changed, .movedWithDoor, .kept, .dropped, .blocked, .removed, .refused, .leftThoughGone:
                nil
            }
        }
    }

    /// The closets the owner may take out or keep, in the room's order, each with whether it is taken out: a box each.
    public static func closetRemovals(_ plan: RoomUpdatePlan) -> [(closetID: String, isRemoved: Bool)] {
        plan.closets.compactMap(\.removalBox)
    }

    /// The closets' shapes the owner has to choose between, theirs and MagicPlan's.
    public static func closetShapeConflicts(_ plan: RoomUpdatePlan) -> [ClosetShapeConflict] {
        plan.closetConflicts.filter { plan.hasLiveConflicts($0.closetID) }
    }

    /// The closets' ceilings the owner has to choose between, theirs and MagicPlan's.
    public static func closetCeilingConflicts(_ plan: RoomUpdatePlan) -> [ValueConflict] {
        plan.conflicts.filter { conflict in
            if case .closetCeiling(let id) = conflict.value { plan.hasLiveConflicts(id) } else { false }
        }
    }

    /// The values to choose between under Answers: every one but the closets' ceilings, which are under Closets.
    public static func answerConflicts(_ plan: RoomUpdatePlan) -> [ValueConflict] {
        plan.conflicts.filter { !isClosets($0) }
    }

    /// A new closet's box: "Made-up Pantry · 3′ 11″ × 2′ 0″ · door-9".
    public static func newClosetLabel(_ foundIndex: Int, in plan: RoomUpdatePlan) -> String {
        guard let closet = plan.closetProposals[foundIndex] else { return newClosetName }
        var parts = [closet.name ?? newClosetName]
        if !closet.openingIDs.isEmpty {
            parts += [ClosetText.size(closet, in: plan.room), closet.openingIDs.joined(separator: ", ")]
        }
        return parts.joined(separator: " · ")
    }

    /// The box that takes a closet out: "Remove Made-up Coat Closet: no longer in the plan; bookcase-1 stands in it in
    /// good and dressed; its door stays". While the closet stops the update, its line beside the box says why
    /// (`whyUpdateIsOff`), and the box only what stands in it and which doors stay: "Remove closet-1".
    public static func closetRemovalLabel(_ closetID: String, in review: RoomUpdateReview) -> String {
        let plan = review.plan
        let isBlocked = plan.blockedClosets.contains(closetID)
        let why = plan.goneClosets[closetID] == nil ? "it has no place in the updated room" : "no longer in the plan"
        let parts = [
            isBlocked ? nil : why,
            isBlocked ? itemsInside(closetID, in: review) : reasonToKeep(closetID, in: review), unreadLayouts(review),
            doorsThatStay(closetID, in: plan),
        ].compactMap { $0 }
        return "Remove \(closetTitle(closetID, in: plan))" + (parts.isEmpty ? "" : ": \(parts.joined(separator: "; "))")
    }

    /// What `--accept-closets` would do that this update does not: "add Made-up Pantry and remove Made-up Coat Closet".
    /// It adds a closet an earlier plan had too, but none that is a room of its own (decision 1464). `nil` when nothing.
    public static func leftClosets(_ plan: RoomUpdatePlan) -> String? {
        var added: [String] = []
        var removed: [String] = []
        for outcome in plan.closets {
            switch outcome {
            case .offered(let index, reason: nil), .offered(let index, reason: .hadEarlier):
                let closet = plan.closetProposals[index]
                added.append(closet?.name ?? "a new closet behind \(list(closet?.openingIDs ?? []))")
            case .leftThoughGone(let id, canRemove: true)
            where plan.goneClosets[id] == true && !isKeptAsTheOwners(id, in: plan):
                removed.append(closetTitle(id, in: plan))
            case .unchanged, .changed, .movedWithDoor, .kept, .dropped, .blocked, .removed, .added, .offered,
                .refused, .leftThoughGone:
                continue
            }
        }
        let parts = [("add", added), ("remove", removed)].filter { !$0.1.isEmpty }.map { "\($0.0) \(list($0.1))" }
        return parts.isEmpty ? nil : parts.joined(separator: " and ")
    }

    /// Why the update cannot be applied, a line for each closet with no place whose removal is not chosen: "closet-1,
    /// which is yours, no longer fits behind its wall. Remove it to update the room."
    public static func whyUpdateIsOff(_ plan: RoomUpdatePlan) -> [String] {
        plan.closets.compactMap { outcome in
            if case .blocked(let id, let why) = outcome { blocked(id, why: why, in: plan) } else { nil }
        }
    }

    /// The two shapes of a conflict in words, "8′ 6½″ × 5′ 3″" and "8′ 6½″ × 6′ 7″", the second with how far it is from
    /// the first when its size does not say it: "the same size, 0′ 8″ away".
    public static func shapes(
        of conflict: ClosetShapeConflict, in plan: RoomUpdatePlan
    ) -> (yours: String, magicPlans: String) {
        let difference = difference(from: conflict.old, to: conflict.new, in: plan)
        let away = difference.moved.map { ", \(length($0)) away" } ?? ""
        let new =
            if difference.sizes.old != difference.sizes.new {
                difference.sizes.new
            } else {
                difference.isMovedAlone ? "the same size" : "the same size with another outline"
            }
        return (difference.sizes.old, new + away)
    }

    /// "Made-up Walk-in's shape".
    public static func shapeTitle(_ closetID: String, in plan: RoomUpdatePlan) -> String {
        "\(closetTitle(closetID, in: plan))'s shape"
    }

    /// "Made-up Walk-in's shape: yours 8′ 6½″ × 5′ 3″, MagicPlan's 8′ 6½″ × 6′ 7″".
    static func shape(of conflict: ClosetShapeConflict, in plan: RoomUpdatePlan) -> String {
        let shapes = shapes(of: conflict, in: plan)
        return "\(shapeTitle(conflict.closetID, in: plan)): yours \(shapes.yours), MagicPlan's "
            + shapes.magicPlans
    }

    private static func isClosets(_ conflict: ValueConflict) -> Bool {
        if case .closetCeiling = conflict.value { true } else { false }
    }

    private static func whyUnchecked(_ reason: RoomUpdatePlan.ClosetOutcome.UncheckedReason) -> String {
        switch reason {
        case .ownRoom(let name): "it is a room of its own in the house, \(name)"
        case .hadEarlier: "an earlier plan had it and this room does not"
        }
    }

    /// The name the closet had before the update, else its ID.
    static func closetTitle(_ closetID: String, in plan: RoomUpdatePlan) -> String {
        plan.before.closet(closetID).map(ClosetText.title) ?? closetID
    }

    private static let newClosetName = "New closet"

    // MARK: Each closet

    private static func unchangedClosets(_ plan: RoomUpdatePlan) -> [String] {
        let titles = plan.closets.compactMap { outcome in
            if case .unchanged(let id) = outcome { closetTitle(id, in: plan) } else { nil }
        }
        return titles.isEmpty ? [] : ["unchanged: \(list(titles))"]
    }

    private static func noWayIn(_ plan: RoomUpdatePlan) -> [String] {
        plan.leavesNoWayIn ? [ClosetText.noWayInAfterUpdate] : []
    }

    /// `besidePickers` leaves out what the closet's pickers show.
    private static func closetLines(
        _ outcome: RoomUpdatePlan.ClosetOutcome, in review: RoomUpdateReview, besidePickers: Bool = false
    ) -> [String] {
        let plan = review.plan
        switch outcome {
        case .unchanged: return []
        case .changed(let id, _):
            let changes = changeLines(id, in: plan)
            // Nothing else is left to differ.
            guard !changes.isEmpty else { return ["\(closetTitle(id, in: plan)): its doors are in another order"] }
            return besidePickers ? changeLines(id, in: plan, besidePickers: true) : changes
        case .movedWithDoor(let id, let by):
            // It follows the first door it still has.
            let door = plan.room.closet(id)?.openingIDs.first
            return ["\(closetTitle(id, in: plan)): moved \(length(by))" + (door.map { " with \($0)" } ?? "")]
                + doorLines(id, in: plan)
        case .kept(let id, let why):
            let changes = changeLines(id, in: plan)
            let asItWas = changes.isEmpty ? "kept as it was" : "otherwise kept as it was"
            return (besidePickers ? changeLines(id, in: plan, besidePickers: true) : changes)
                + ["\(closetTitle(id, in: plan)): \(asItWas): \(why)"]
        case .dropped(let id, let why):
            let count = Set((review.closetContents[id] ?? [:]).values.joined()).count
            let items = count == 0 ? nil : "\(count) item\(count == 1 ? " stands" : "s stand") in it"
            let gone = plan.goneClosets[id] == nil ? "" : " is gone from the plan and"
            let parts = [why, items, unreadLayouts(review)].compactMap { $0 }
            return ["\(closetTitle(id, in: plan))\(gone) will be removed: \(parts.joined(separator: "; "))"]
        case .blocked(let id, let why): return [blocked(id, why: why, in: plan)]
        case .removed(let id):
            let parts = [
                plan.goneClosets[id] == nil
                    ? "has no place in the updated room and will be removed" : "is gone from the plan: will be removed",
                itemsInside(id, in: review), unreadLayouts(review), doorsThatStay(id, in: plan),
            ].compactMap { $0 }
            return ["\(closetTitle(id, in: plan)) \(parts.joined(separator: "; "))"]
        case .added(let id, let index): return ["\(newClosetLabel(index, in: plan)): will be added as \(id)"]
        case .offered(let index, let reason):
            return ["\(newClosetLabel(index, in: plan)): not chosen\(reason.map { "; \(whyUnchecked($0))" } ?? "")"]
        case .refused(let index, let why):
            let name = plan.closetProposals[index]?.name ?? newClosetLabel(index, in: plan)
            return ["\(name): can't be added: \(why)"]
        case .leftThoughGone(let id, let canRemove):
            let why: String
            if !canRemove {
                why = (["kept"] + [unreadLayouts(review)].compactMap { $0 }).joined(separator: "; ")
            } else if isKeptAsTheOwners(id, in: plan) {
                why = "kept, and yours from now on"
            } else {
                why = "kept" + (reasonToKeep(id, in: review).map { "; \($0)" } ?? "")
            }
            return ["\(closetTitle(id, in: plan)) is gone from the plan: \(why)"] + doorLines(id, in: plan)
        }
    }

    private static func blocked(_ closetID: String, why: String, in plan: RoomUpdatePlan) -> String {
        let title = closetTitle(closetID, in: plan)
        // Asked about only when MagicPlan's ceiling gives the closet a place.
        let mayTakeCeiling = plan.conflicts.contains { $0.value == .closetCeiling(closetID: closetID) && $0.keepsOld }
        let subject =
            if plan.goneClosets[closetID] != nil {
                "\(title) is gone from the plan and"
            } else if plan.before.closet(closetID).map(ClosetUpdate.isDrawn) ?? false {
                "\(title), which is yours,"
            } else if mayTakeCeiling {
                "\(title), whose ceiling may be yours,"
            } else if let builtIns = plan.before.closet(closetID)?.fixedFeatures?.count {
                "\(title), which has \(ClosetText.builtInCount(builtIns)),"
            } else {
                "\(title), whose shape may be yours,"
            }
        // "it no longer fits behind its wall" says it all.
        let fault =
            why.hasPrefix("it no longer fits") ? String(why.dropFirst(3)) : "has no place in the updated room: \(why)"
        let mayTakeShape = plan.closetConflicts.contains { $0.closetID == closetID && $0.keepsOld }
        let way = mayTakeCeiling ? " or take MagicPlan's ceiling" : mayTakeShape ? " or take MagicPlan's shape" : ""
        return "\(subject) \(fault). Remove it\(way) to update the room."
    }

    /// Whether the owner chose to keep a closet gone from the plan, which made it theirs (decision 1461).
    private static func isKeptAsTheOwners(_ closetID: String, in plan: RoomUpdatePlan) -> Bool {
        plan.room.closet(closetID).map(ClosetUpdate.isDrawn) ?? false
    }

    /// Why the defaults leave a closet gone from the plan, when they do for a reason of its own: what is in it, or a
    /// shape that is not known to be MagicPlan's.
    private static func reasonToKeep(_ closetID: String, in review: RoomUpdateReview) -> String? {
        if let items = itemsInside(closetID, in: review) { return items }
        return review.unread.isEmpty && review.plan.goneClosets[closetID] == false ? "its shape may be yours" : nil
    }

    /// "the layout old cannot be read", since it may have furniture in a closet that goes; `nil` when every layout was.
    private static func unreadLayouts(_ review: RoomUpdateReview) -> String? {
        guard !review.unread.isEmpty else { return nil }
        return
            "the layout\(review.unread.count == 1 ? "" : "s") \(list(review.unread.map { review.variantTitles[$0] ?? $0 })) cannot be read"
    }

    /// "bookcase-1 stands in it in good and dressed", the layouts that hold the same items together, then "shelving-1 is
    /// built into it"; `nil` for an empty closet.
    private static func itemsInside(_ closetID: String, in review: RoomUpdateReview) -> String? {
        var groups: [(items: [String], variants: [String])] = []
        for variant in review.variantNames {
            guard let items = review.closetContents[closetID]?[variant], !items.isEmpty else { continue }
            if let index = groups.firstIndex(where: { $0.items == items }) {
                groups[index].variants.append(review.variantTitles[variant] ?? variant)
            } else {
                groups.append((items, [review.variantTitles[variant] ?? variant]))
            }
        }
        var parts = groups.map { group in
            "\(list(group.items)) \(group.items.count == 1 ? "stands" : "stand") in it in \(list(group.variants))"
        }
        if let builtIns = review.plan.before.closet(closetID)?.fixedFeatures?.map(\.id), !builtIns.isEmpty {
            parts.append("\(list(builtIns)) \(builtIns.count == 1 ? "is" : "are") built into it")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    // MARK: What changed

    /// A line for each of the closet's size or place, name, ceiling and doors that the update changes; with
    /// `besidePickers`, without the size, the ceiling and the move its pickers show.
    private static func changeLines(
        _ closetID: String, in plan: RoomUpdatePlan, besidePickers: Bool = false
    ) -> [String] {
        guard let old = plan.before.closet(closetID), let new = plan.room.closet(closetID) else { return [] }
        let shape = besidePickers ? closetShapeConflicts(plan).first { $0.closetID == closetID } : nil
        let showsCeiling =
            besidePickers && closetCeilingConflicts(plan).contains { $0.value == .closetCeiling(closetID: closetID) }
        var changes: [String] = []
        if let shape {
            // `shapes(of:in:)` says how far MagicPlan's is from the owner's.
            let shown = difference(from: shape.old, to: shape.new, in: plan).moved.map(length)
            let moved = old.outline == new.outline ? nil : difference(from: old, to: new, in: plan).moved.map(length)
            if let moved, moved != shown { changes.append("moved \(moved)") }
        } else if old.outline != new.outline {
            let difference = difference(from: old, to: new, in: plan)
            let moved = difference.moved.map { "moved \(length($0))" }
            if difference.isMovedAlone, let moved {
                changes.append(moved)
            } else if difference.sizes.old != difference.sizes.new {
                changes.append("\(difference.sizes.old) → \(difference.sizes.new)" + (moved.map { " and \($0)" } ?? ""))
            } else {
                changes.append("its outline changed" + (moved.map { " and it \($0)" } ?? ""))
            }
        }
        if let name = new.name, name != old.name { changes.append("now named \(name)") }
        if old.ceilingHeight != new.ceilingHeight, !showsCeiling {
            let (from, to) = (Length.feetAndInches(old.ceilingHeight), Length.feetAndInches(new.ceilingHeight))
            changes.append(from == to ? "its ceiling changed by \(underHalfAnInch)" : "its ceiling \(from) → \(to)")
        }
        return changes.map { "\(ClosetText.title(old)): \($0)" } + doorLines(closetID, in: plan)
    }

    /// "closet-1: door-6 is gone; it keeps door-7", for a closet that loses or gains a door.
    private static func doorLines(_ closetID: String, in plan: RoomUpdatePlan) -> [String] {
        guard let old = plan.before.closet(closetID), let new = plan.room.closet(closetID) else { return [] }
        let lost = old.openingIDs.filter { !new.openingIDs.contains($0) }
        let gained = new.openingIDs.filter { !old.openingIDs.contains($0) }
        let gone = lost.filter { plan.room.opening($0) == nil }
        let windows = lost.filter { plan.room.opening($0)?.kind == .window }
        let others = lost.filter { !gone.contains($0) && !windows.contains($0) }
        func say(_ ids: [String], _ one: String, _ several: String) -> [String] {
            ids.isEmpty ? [] : ["\(list(ids)) \(ids.count == 1 ? one : several)"]
        }
        var parts = say(gone, "is gone", "are gone")
        parts += say(windows, "is now a window", "are now windows")
        parts += say(others, "no longer leads into it", "no longer lead into it")
        let kept = old.openingIDs.filter(new.openingIDs.contains)
        if !lost.isEmpty, !kept.isEmpty { parts.append("it keeps \(list(kept))") }
        parts += say(gained, "now leads into it", "now lead into it")
        return parts.isEmpty ? [] : ["\(ClosetText.title(old)): \(parts.joined(separator: "; "))"]
    }

    /// "its doors stay", or "door-7 stays" when the other is gone; `nil` when none is left.
    private static func doorsThatStay(_ closetID: String, in plan: RoomUpdatePlan) -> String? {
        let doors = plan.before.closet(closetID)?.openingIDs ?? []
        let left = doors.filter { id in plan.room.opening(id).map { $0.kind != .window } ?? false }
        guard !left.isEmpty else { return nil }
        guard left.count == doors.count else { return "\(list(left)) \(left.count == 1 ? "stays" : "stay")" }
        return left.count == 1 ? "its door stays" : "its doors stay"
    }

    /// Both closets' sizes, along and across the wall of a door they share when they have one, so that the two compare.
    private static func sizes(of old: Closet, _ new: Closet, in plan: RoomUpdatePlan) -> (old: String, new: String) {
        let shared = old.openingIDs.filter(new.openingIDs.contains)
        func size(_ closet: Closet, in rooms: [Room]) -> String {
            var measured = closet
            for room in rooms {
                for door in shared + closet.openingIDs {
                    measured.openingIDs = [door]
                    if let size = measured.sizeText(in: room) { return size }
                }
            }
            return ClosetText.size(closet, in: plan.room)
        }
        return (size(old, in: [plan.before]), size(new, in: [plan.room, plan.before]))
    }

    /// How the place and size of `new` differ from those of `old`. `moved` is how far it is from it, in meters, beyond
    /// what its new size explains: `nil` when an edge stays where it was each way, or for too little to read beside a
    /// change of size or outline. `isMovedAlone` when nothing but the place differs.
    private static func difference(
        from old: Closet, to new: Closet, in plan: RoomUpdatePlan
    ) -> (sizes: (old: String, new: String), moved: Double?, isMovedAlone: Bool) {
        let sizes = sizes(of: old, new, in: plan)
        let middle = { (corners: [Vec2]) in corners.reduce(Vec2.zero, +) * (1 / Double(max(corners.count, 1))) }
        let offset = middle(new.outline) - middle(old.outline)
        var shifted = old
        shifted.outline = old.outline.map { $0 + offset }
        if sizes.old == sizes.new, HouseClosetAttach.sameOutline(shifted, new, within: Length.metersPerInch / 2) {
            return (sizes, offset.length, true)
        }
        let doors = (old.openingIDs + new.openingIDs).lazy
        let wall = doors.compactMap { plan.room.opening($0)?.segment(in: plan.room) }.first
        let along = wall.map { $0.b - $0.a } ?? Vec2(x: 1, z: 0)
        // Both edges one way: they moved together by as much as the one that moved less.
        func shift(_ x: Double, _ z: Double) -> Double {
            let places = [old, new].map { closet in closet.outline.map { $0.x * x + $0.z * z } }
            guard let low = places[0].min(), let high = places[0].max(), let newLow = places[1].min(),
                let newHigh = places[1].max(), (newLow - low) * (newHigh - high) > 0
            else { return 0 }
            return min(abs(newLow - low), abs(newHigh - high)) / along.length
        }
        let moved = Vec2(x: shift(along.x, along.z), z: shift(-along.z, along.x)).length
        return (sizes, Length.feetAndInches(moved) == Length.feetAndInches(0) ? nil : moved, false)
    }

    private static let underHalfAnInch = "less than half an inch"

    /// `meters` in feet and inches, or "less than half an inch" for what would read as nothing.
    private static func length(_ meters: Double) -> String {
        let text = Length.feetAndInches(meters)
        return text == Length.feetAndInches(0) ? underHalfAnInch : text
    }
}
