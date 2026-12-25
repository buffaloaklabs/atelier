import AtelierCore
import Foundation

/// A closet whose shape both the owner and MagicPlan changed since the previous import, or that may have been (decision
/// 1458).
public struct ClosetShapeConflict: Sendable, Equatable, Identifiable {
    public var closetID: String
    /// The house's closet before the update.
    public var old: Closet
    /// The same closet in MagicPlan's shape, in the house room's frame.
    public var new: Closet
    /// Whether the owner's shape is kept, by the owner's choice or by default.
    public var keepsOld: Bool
    public var keepsOldByDefault: Bool

    public var id: String { closetID }
}

/// A found room of the newer plan to record as a closet of the updated room.
struct PlannedAttachment: Sendable, Equatable {
    var foundIndex: Int
    var closetID: String
    /// Whether the closet's ceiling is still to measure.
    var ceilingUnconfirmed: Bool
}

/// What a room update does with the closets the room has and those new in the plan (decisions 1457 to 1461).
struct ClosetUpdate {
    /// The updated room with its closets and closet doors.
    var room: Room
    /// One for each closet of the room before the update, in its order, then one for each new in the plan, in the plan's.
    var outcomes: [RoomUpdatePlan.ClosetOutcome]
    var shapeConflicts: [ClosetShapeConflict]
    /// One for each closet matched to a found room and still in the room, and for each new one added. `ceilingUnconfirmed`
    /// is as the plan has it: the caller, which knows what the owner measured, clears it for those.
    var attachments: [PlannedAttachment]
    /// Each new closet, added or not, by its `foundIndex`.
    var proposals: [Int: Closet] = [:]
    /// Each closet gone from the plan, to whether the defaults take it out.
    var gone: [String: Bool] = [:]
    /// `RoomUpdatePlan.closetRemovalDefaults`, which `make(choices:_:)` fills.
    var removalDefaults: [String: Bool] = [:]

    /// The closets of the room that are one of the plan's.
    private var matched: Set<String> = []
    /// The closets whose ceiling is the owner's to choose, or MagicPlan's, which may cost one its place.
    private var ceilingConflicts: Set<String> = []
    /// The closets whose shape is asked about although MagicPlan's does not fit now: those `make(choices:_:)` found.
    private var asksShape: Set<String> = []

    /// Chooses between a closet's `old` ceiling and MagicPlan's `new`, given MagicPlan's at the previous import, `was`, and
    /// says whether that is a conflict the owner is shown.
    typealias SettleCeiling = (
        _ closetID: String, _ old: Double, _ new: Double, _ was: Double?
    ) -> (height: Double, isConflict: Bool)

    /// A drawn closet's door turned less than this, in degrees, has not turned.
    static let unturned = 0.1

    /// `run`'s update by `choices`, with what each removal box shows with no choice made of it, and with a conflict too for
    /// each shape the owner kept that only keeping it leaves no room for MagicPlan's: two neighbors' new shapes may fit
    /// together and neither beside the other's old one. Taking MagicPlan's back would undo it, so the choice stays on the
    /// review. One that neither answer changes is no conflict. `run` makes the update by the choices and the closets to
    /// ask about that it is given; its last call is the one returned.
    static func make(
        choices: RoomUpdateChoices, _ run: (_ choices: RoomUpdateChoices, _ asking: Set<String>) -> ClosetUpdate
    ) -> ClosetUpdate {
        let first = run(choices, [])
        let unasked = choices.keepOldShape.filter(\.value).keys.filter { id in
            // Only a closet the plan has can take MagicPlan's shape.
            first.matched.contains(id) && !first.shapeConflicts.contains { $0.closetID == id }
        }
        let asked = unasked.filter { id in
            var other = choices
            other.keepOldShape[id] = false
            let taken = run(other, [])
            return taken.shapeConflicts.contains { $0.closetID == id }
                && (taken.outcomes != first.outcomes || taken.room.closets != first.room.closets)
        }
        var chosen: [String: Bool] = [:]
        for id in choices.closetRemovals.keys {
            var other = choices
            other.closetRemovals[id] = nil
            chosen[id] = run(other, Set(asked)).outcomes.compactMap(\.removalBox).first { $0.closetID == id }?.isRemoved
        }
        var update = unasked.isEmpty && choices.closetRemovals.isEmpty ? first : run(choices, Set(asked))
        // A box nobody chose shows its default already.
        for box in update.outcomes.compactMap(\.removalBox) where choices.closetRemovals[box.closetID] == nil {
            update.removalDefaults[box.closetID] = box.isRemoved
        }
        update.removalDefaults.merge(chosen) { _, new in new }
        return update
    }

    /// The closets of `old` on `room`, the updated room with its ceiling and openings settled and those the owner added
    /// by hand kept. `reading` is what the plan and the records say of them, `contents` the items in each, `unread` the
    /// variants whose layout cannot be read and `usedIDs` the IDs no new closet takes. `settleCeiling` chooses between the
    /// owner's ceiling and MagicPlan's as for any other value (decision 1052), given MagicPlan's at the previous import.
    /// The shapes of `asking` are the owner's to choose though MagicPlan's do not fit.
    ///
    /// A closet is on the room only when the room with it reports nothing under `/closets`. Its ceiling is held against
    /// its doors only when the update changes it or adds one, so a closet stored too low is still carried (decision
    /// 1430).
    static func make(
        old: Room, room: Room, correspondence: RoomCorrespondence, reading: ClosetReading, contents: ClosetContents,
        unread: [String], usedIDs: Set<String>, choices: RoomUpdateChoices, asking: Set<String> = [],
        settleCeiling: SettleCeiling
    ) -> ClosetUpdate {
        var update = ClosetUpdate(room: room, outcomes: [], shapeConflicts: [], attachments: [])
        update.room.closets = nil
        update.asksShape = asking
        let closets = old.closets ?? []
        let sources = Sources(
            old: old, room: room, correspondence: correspondence, reading: reading, contents: contents, unread: unread,
            choices: choices)
        update.matched = Set(sources.matches.keys)
        for closet in closets where sources.isGone(closet) {
            update.gone[closet.id] = sources.isTakenOutByDefault(closet)
        }
        for (index, closet) in closets.enumerated() {
            let owners = update.ownersPlaces(among: closets[(index + 1)...], sources: sources)
            if let proposal = sources.matches[closet.id] {
                update.settle(
                    closet, as: proposal, sources: sources, clearOf: owners, settleCeiling: settleCeiling)
            } else {
                update.carry(closet, sources: sources, clearOf: owners)
            }
        }
        update.addNewClosets(from: sources, usedIDs: usedIDs)
        return update
    }

    // MARK: One closet

    /// Puts a closet the plan does not have on the room as it is, with the doors it still has: moved with the first of
    /// them when the owner drew it. One gone from the plan may be taken out instead.
    private mutating func carry(_ closet: Closet, sources: Sources, clearOf owners: [Closet]) {
        if sources.isTakenOut(closet) {
            outcomes.append(.removed(closetID: closet.id))
            return
        }
        var house = closet
        house.openingIDs = sources.remainingDoors(of: closet)
        var whyUnmoved: String?
        if sources.isDrawn(closet), let move = sources.followed(closet) {
            var moved = house
            moved.outline = move.closet.outline
            moved.fixedFeatures = move.closet.fixedFeatures
            let problems = problems(with: moved, asksCeiling: false, clearOf: owners)
            if problems.isEmpty {
                place(moved)
                outcomes.append(.movedWithDoor(closetID: closet.id, by: move.distance))
                return
            }
            whyUnmoved = "it would not fit if it moved with \(move.doorID)"
        }
        let problems = problems(with: house, asksCeiling: false)
        guard problems.isEmpty else {
            lose(closet, problems: problems, sources: sources)
            return
        }
        if sources.isMadeTheOwners(closet) {
            house.sourceUID = nil
            house.origin = .annotated
        }
        place(house)
        if let whyUnmoved {
            outcomes.append(.kept(closetID: closet.id, why: whyUnmoved))
        } else if sources.isGone(closet) {
            outcomes.append(.leftThoughGone(closetID: closet.id, canRemove: sources.unread.isEmpty))
        } else if sources.isOutOfReach(closet) {
            let why = "the plan still has it, but not as a closet behind a door of this room"
            outcomes.append(.kept(closetID: closet.id, why: why))
        } else {
            outcomes.append(Self.outcome(of: house, from: closet))
        }
    }

    /// Settles a closet that is `proposal` in the plan: its shape by three-way comparison, its ceiling by
    /// `settleCeiling`, its name and its doors. MagicPlan's version is left alone when it cannot be used.
    private mutating func settle(
        _ closet: Closet, as proposal: ClosetProposal, sources: Sources, clearOf owners: [Closet],
        settleCeiling: SettleCeiling
    ) {
        let plan = proposal.closet
        let was = sources.previous(of: closet, as: proposal)
        var house = closet
        house.openingIDs = sources.remainingDoors(of: closet)
        house.sourceUID = plan.sourceUID ?? closet.sourceUID

        if let entry = sources.old.mainEntryID, plan.openingIDs.contains(entry), !closet.openingIDs.contains(entry) {
            keep(
                house, of: closet, as: proposal, sources: sources,
                why: "MagicPlan's doors into it include \(entry), the room's main entry")
            return
        }

        // What MagicPlan drew in the closet and has moved with its walls does not keep the old shape (decision 1816).
        var plansShape = house
        plansShape.outline = plan.outline
        plansShape.fixedFeatures = sources.builtIns(of: closet, movedWith: proposal)
        let doorSets = sources.doorSets(for: house, plan: plan)
        // `version` with the first of `doorSets` it fits with, or what is wrong with it with the last.
        func fitted(
            _ version: Closet, asksCeiling: (Closet) -> Bool
        ) -> (closet: Closet?, problems: [ValidationIssue]) {
            var found: [ValidationIssue] = []
            for doors in doorSets {
                var candidate = version
                candidate.openingIDs = doors
                found = problems(with: candidate, asksCeiling: asksCeiling(candidate), clearOf: owners)
                if found.isEmpty { return (candidate, []) }
            }
            return (nil, found)
        }

        // The shape.
        var shaped = plansShape
        let planProblems = fitted(shaped, asksCeiling: { _ in false }).problems
        let isOwners: Bool
        switch Self.comparison(house: closet, plan: plan, was: was) {
        case .same:
            isOwners = true
        case .plansAlone:
            isOwners = false
        case .ownersAlone:
            // Nothing to ask, unless the owner's has no place left and MagicPlan's has.
            let asks = planProblems.isEmpty && !problems(with: house, asksCeiling: false).isEmpty
            isOwners = asks ? conflict(closet, plan: plan, keepsOldByDefault: true, sources: sources) : true
        case .both(let keepsOldByDefault):
            isOwners =
                planProblems.isEmpty || asksShape.contains(closet.id)
                ? conflict(closet, plan: plan, keepsOldByDefault: keepsOldByDefault, sources: sources) : false
        }
        if !isOwners, !planProblems.isEmpty {
            keep(
                house, of: closet, as: proposal, sources: sources,
                why: RoomUpdatePlan.closetReason(planProblems, ofPlan: true))
            return
        }
        if isOwners { shaped = house }

        // A ceiling is held against the doors only when the update changes it or adds one.
        let asksCeiling = { (version: Closet) in
            version.ceilingHeight != closet.ceilingHeight || !Set(version.openingIDs).isSubset(of: closet.openingIDs)
        }

        // The ceiling. One MagicPlan took from the floor or a default says nothing new, so it is settled as unchanged.
        let isCeilingChanged = abs(plan.ceilingHeight - closet.ceilingHeight) > RoomUpdatePlan.sameValue
        if isCeilingChanged {
            var raised = shaped
            raised.ceilingHeight = plan.ceilingHeight
            let earlier = proposal.ceilingUnconfirmed ? plan.ceilingHeight : was?.ceilingHeight
            let withPlans = fitted(raised, asksCeiling: { _ in true })
            let ceilingProblems = withPlans.problems.filter { issue in
                // A built-in too tall for it is the ceiling's fault too.
                issue.path.hasSuffix("/ceilingHeight")
                    || issue.path.contains("/fixedFeatures/") && issue.path.hasSuffix("/height")
            }
            var raisedHouse = house
            raisedHouse.ceilingHeight = plan.ceilingHeight
            let isUsable =
                ceilingProblems.isEmpty
                && (withPlans.closet != nil || isOwners && problems(with: raisedHouse, asksCeiling: true).isEmpty)
            // The owner's ceiling, though MagicPlan's did not change, is asked about when only MagicPlan's gives the
            // closet a place.
            let asks =
                isUsable && !proposal.ceilingUnconfirmed && fitted(shaped, asksCeiling: asksCeiling).closet == nil
                && !problems(with: house, asksCeiling: false).isEmpty
            let isUnchanged = earlier.map { abs($0 - plan.ceilingHeight) <= RoomUpdatePlan.sameValue } ?? false
            // One that cannot be used is no choice, so it is settled as unchanged too, which asks nothing.
            let settled = settleCeiling(
                closet.id, closet.ceilingHeight, plan.ceilingHeight,
                !isUsable ? plan.ceilingHeight : asks && isUnchanged ? nil : earlier)
            shaped.ceilingHeight = settled.height
            if settled.isConflict { ceilingConflicts.insert(closet.id) }
            let isTaken = shaped.ceilingHeight != closet.ceilingHeight
            if !ceilingProblems.isEmpty, isTaken || !isUnchanged {
                // Neither of MagicPlan's is used, so the shapes are no choice, whichever was chosen.
                shapeConflicts.removeAll { $0.closetID == closet.id }
                keep(
                    house, of: closet, as: proposal, sources: sources,
                    why: RoomUpdatePlan.closetReason(ceilingProblems, ofPlan: true))
                return
            }
        }

        // The name: the owner's, unless there is none or it is still MagicPlan's earlier label.
        if closet.name == nil || closet.name == was?.name { shaped.name = plan.name ?? closet.name }

        let result = fitted(shaped, asksCeiling: asksCeiling)
        guard let fitting = result.closet else {
            // The owner's shape has no room for a door the plan adds: it keeps its own, and the ceiling settled above.
            var raised = house
            raised.ceilingHeight = shaped.ceilingHeight
            if isOwners, problems(with: raised, asksCeiling: true).isEmpty { house = raised }
            // The ceiling a door rises above may be the owner's, not MagicPlan's.
            let isOwnersCeiling =
                shaped.ceilingHeight == closet.ceilingHeight
                && result.problems.first?.path.hasSuffix("/ceilingHeight") == true
            keep(
                house, of: closet, as: proposal, sources: sources,
                why: isOwners
                    ? "MagicPlan's doors into it do not fit your version of it"
                    : RoomUpdatePlan.closetReason(result.problems, ofPlan: !isOwnersCeiling))
            return
        }
        place(fitting)
        outcomes.append(Self.outcome(of: fitting, from: closet))
        attach(fitting, from: closet, as: proposal)
    }

    /// Keeps the house's version of a matched closet, `why` saying what is wrong with MagicPlan's, or loses the closet
    /// when that has no place either.
    private mutating func keep(
        _ house: Closet, of closet: Closet, as proposal: ClosetProposal, sources: Sources, why: String
    ) {
        let problems = problems(with: house, asksCeiling: false)
        guard problems.isEmpty else {
            // With no door of its own left, only the plan's version had a way in.
            lose(closet, problems: problems, sources: sources, whyWithoutDoors: why)
            return
        }
        // MagicPlan's shape was chosen and is not used, so there is nothing to choose.
        shapeConflicts.removeAll { $0.closetID == closet.id && !$0.keepsOld }
        place(house)
        outcomes.append(.kept(closetID: closet.id, why: why))
        attach(house, from: closet, as: proposal)
    }

    /// Leaves a closet with no place off the room: MagicPlan's own is dropped, and one with built-ins, whose shape is the
    /// owner's, whose ceiling is theirs to choose, or that they chose to keep though it is gone from the plan, stops the update until its
    /// removal is chosen.
    private mutating func lose(
        _ closet: Closet, problems: [ValidationIssue], sources: Sources, whyWithoutDoors: String? = nil
    ) {
        let why =
            sources.remainingDoors(of: closet).isEmpty
            ? whyWithoutDoors ?? sources.lostDoors(of: closet) : RoomUpdatePlan.closetReason(problems)
        // What is built into it was entered by hand, and goes only when the owner says so (decision 1813).
        if closet.fixedFeatures == nil, !sources.isOwnersShape(closet), !ceilingConflicts.contains(closet.id),
            !sources.isMadeTheOwners(closet)
        {
            outcomes.append(.dropped(closetID: closet.id, why: why))
        } else if sources.choices.closetRemovals[closet.id] == true {
            outcomes.append(.removed(closetID: closet.id))
        } else {
            outcomes.append(.blocked(closetID: closet.id, why: why))
        }
    }

    /// Records a shape conflict and returns whether the owner's shape is kept.
    private mutating func conflict(
        _ closet: Closet, plan: Closet, keepsOldByDefault: Bool, sources: Sources
    ) -> Bool {
        var new = closet
        new.outline = plan.outline
        let keepsOld = sources.choices.keepOldShape[closet.id] ?? keepsOldByDefault
        shapeConflicts.append(
            ClosetShapeConflict(
                closetID: closet.id, old: closet, new: new, keepsOld: keepsOld, keepsOldByDefault: keepsOldByDefault))
        return keepsOld
    }

    private mutating func attach(_ closet: Closet, from old: Closet, as proposal: ClosetProposal) {
        // MagicPlan's own ceiling left aside says nothing of the one that stands.
        let isLeftAside =
            abs(proposal.closet.ceilingHeight - old.ceilingHeight) > RoomUpdatePlan.sameValue
            && closet.ceilingHeight == old.ceilingHeight
        attachments.append(
            PlannedAttachment(
                foundIndex: proposal.foundIndex, closetID: closet.id,
                ceilingUnconfirmed: proposal.ceilingUnconfirmed || isLeftAside))
    }

    private static func outcome(of closet: Closet, from old: Closet) -> RoomUpdatePlan.ClosetOutcome {
        let isSame =
            closet.outline == old.outline && closet.ceilingHeight == old.ceilingHeight && closet.name == old.name
            && closet.openingIDs == old.openingIDs
        return isSame ? .unchanged(closetID: old.id) : .changed(closetID: old.id, from: old)
    }

    // MARK: Checks

    /// Where the owner's closets among `closets`, those still to come, are to stand: a drawn one where its door takes it
    /// when it fits there clear of the others, else where it was, since `carry` leaves it there. One of MagicPlan's kept
    /// though it is gone from the plan counts too, while it has a place.
    private func ownersPlaces(among closets: ArraySlice<Closet>, sources: Sources) -> [Closet] {
        let standing = closets.compactMap(sources.ownersPlace).filter {
            sources.isOwnersShape($0) || problems(with: $0, asksCeiling: false).isEmpty
        }
        var places = standing.map { closet in
            guard sources.isDrawn(closet), let move = sources.followed(closet) else { return closet }
            return move.closet
        }
        // One that stays may be in the way of another that moves, so the rest are looked at again.
        var isSettled = false
        while !isSettled {
            isSettled = true
            for index in places.indices where places[index].outline != standing[index].outline {
                var others = places
                others.remove(at: index)
                if problems(with: places[index], asksCeiling: false, clearOf: others).isEmpty { continue }
                places[index] = standing[index]
                isSettled = false
            }
        }
        return places
    }

    /// What validation finds wrong with the closets of the room with `closet` added, and with its ceiling under its doors
    /// when `asksCeiling`. `owners` are the owner's closets still to come, which nothing may
    /// take the place of.
    private func problems(with closet: Closet, asksCeiling: Bool, clearOf owners: [Closet] = []) -> [ValidationIssue] {
        let candidate = adding(closet)
        var issues = candidate.normalized().issues.filter { $0.path.hasPrefix("/closets") }
        if asksCeiling, let issue = candidate.closetCeilingIssue(closet.id) { issues.append(issue) }
        var others = candidate
        others.closets = owners
        if case .closet(let id) = others.closetConflict(of: closet.outline, replacing: nil) {
            issues.append(
                ValidationIssue(
                    path: "/closets/\((candidate.closets?.count ?? 1) - 1)/outline",
                    problem: "reaches into closet '\(id)'"))
        }
        return issues
    }

    /// The room with `closet` and its doors made closet doors; a passage stays one.
    private func adding(_ closet: Closet) -> Room {
        var candidate = room
        for index in candidate.openings.indices
        where candidate.openings[index].kind == .door && closet.openingIDs.contains(candidate.openings[index].id) {
            candidate.openings[index].kind = .closetDoor
        }
        candidate.closets = (room.closets ?? []) + [closet]
        return candidate
    }

    private mutating func place(_ closet: Closet) {
        room = adding(closet)
    }

    // MARK: Comparison

    /// Whose shape a closet has, comparing the house's, MagicPlan's now and MagicPlan's at the previous import.
    private enum Comparison {
        /// The house's is MagicPlan's.
        case same
        /// Only MagicPlan changed it, or nothing says the owner did.
        case plansAlone
        /// Only the owner changed it.
        case ownersAlone
        case both(keepsOldByDefault: Bool)
    }

    private static func comparison(house: Closet, plan: Closet, was: Closet?) -> Comparison {
        if isSameShape(house, plan) { return .same }
        guard let was else { return house.origin == .annotated ? .both(keepsOldByDefault: true) : .plansAlone }
        if isSameShape(house, was) { return .plansAlone }
        return isSameShape(plan, was) ? .ownersAlone : .both(keepsOldByDefault: false)
    }

    /// Whether a room's closet is the owner's drawing, which MagicPlan never had.
    static func isDrawn(_ closet: Closet) -> Bool {
        closet.sourceUID == nil && closet.origin != .detected
    }

    static func isSameShape(_ one: Closet, _ other: Closet) -> Bool {
        HouseClosetAttach.sameOutline(one, other, within: RoomUpdatePlan.unchanged)
    }
}

// MARK: - What is known of each closet

extension ClosetUpdate {
    /// The two rooms, the plan's closets brought into the house room's frame and opening IDs, and which is which.
    struct Sources {
        let old: Room
        /// The updated room before any closet.
        let room: Room
        let choices: RoomUpdateChoices
        let reading: ClosetReading
        /// The items in each closet, and the variants whose layout cannot be read.
        let contents: ClosetContents
        let unread: [String]
        /// What moves the found parent's frame onto the house room's.
        let shift: Vec2
        /// The plan's closets, in its order.
        let proposals: [ClosetProposal]
        /// A house closet's ID to the plan's closet it is.
        let matches: [String: ClosetProposal]

        init(
            old: Room, room: Room, correspondence: RoomCorrespondence, reading: ClosetReading,
            contents: ClosetContents, unread: [String], choices: RoomUpdateChoices
        ) {
            self.old = old
            self.room = room
            self.choices = choices
            self.reading = reading
            self.contents = contents
            self.unread = unread
            shift = correspondence.shift
            proposals = reading.proposals.map { proposal in
                var moved = proposal
                moved.closet.outline = proposal.closet.outline.map {
                    MagicPlanImporter.round($0 + correspondence.shift)
                }
                moved.closet.openingIDs = proposal.closet.openingIDs.compactMap { correspondence.openingIDs[$0] }
                return moved
            }
            matches = Self.matches(of: old.closets ?? [], among: proposals, reading: reading, room: room)
        }

        /// By uid; then a detected closet without one by its outline; then one whose uid the plan no longer has by a
        /// recognized closet behind the same door, else over the same place, which MagicPlan drew again (decision 1457).
        /// A uid two found rooms or two house closets hold matches neither.
        private static func matches(
            of closets: [Closet], among proposals: [ClosetProposal], reading: ClosetReading, room: Room
        ) -> [String: ClosetProposal] {
            let held = Dictionary(grouping: closets.compactMap(\.sourceUID), by: { $0 }).mapValues(\.count)
            var free = proposals.filter { proposal in
                guard let uid = proposal.closet.sourceUID else { return true }
                return !reading.sharedUIDs.contains(uid) && held[uid, default: 0] <= 1
            }
            var matches: [String: ClosetProposal] = [:]
            func match(_ closet: Closet, _ isSame: (ClosetProposal) -> Bool) {
                guard matches[closet.id] == nil, let index = free.firstIndex(where: isSame) else { return }
                matches[closet.id] = free.remove(at: index)
            }
            for closet in closets {
                guard let uid = closet.sourceUID else { continue }
                match(closet) { $0.closet.sourceUID == uid }
            }
            for closet in closets where closet.sourceUID == nil && closet.origin == .detected {
                match(closet) { HouseClosetAttach.sameOutline(closet, $0.closet) }
            }
            let gone = closets.filter { closet in
                closet.sourceUID.map { !reading.uids.contains($0) && held[$0] == 1 } ?? false
            }
            for closet in gone {
                match(closet) { $0.recognized && !Set($0.closet.openingIDs).isDisjoint(with: closet.openingIDs) }
            }
            for closet in gone {
                var alone = room
                alone.closets = [closet]
                match(closet) {
                    $0.recognized
                        && alone.closetConflict(of: $0.closet.outline, replacing: nil) == .closet(id: closet.id)
                }
            }
            return matches
        }

        /// The owner's drawing: MagicPlan never had it, so nothing in a plan replaces it.
        func isDrawn(_ closet: Closet) -> Bool { ClosetUpdate.isDrawn(closet) }

        /// Whether the closet's shape is the owner's: drawn, or not MagicPlan's at the previous import, or with nothing to
        /// compare not marked as MagicPlan's.
        func isOwnersShape(_ closet: Closet) -> Bool {
            if isDrawn(closet) { return true }
            guard let was = previous(of: closet, as: matches[closet.id]) else { return closet.origin != .detected }
            return !ClosetUpdate.isSameShape(closet, was)
        }

        /// MagicPlan's version of `closet` at the previous import.
        func previous(of closet: Closet, as proposal: ClosetProposal?) -> Closet? {
            (closet.sourceUID ?? proposal?.closet.sourceUID).flatMap { reading.previous[$0] }
        }

        /// The doors of `closet` that are still in the room and no window.
        func remainingDoors(of closet: Closet) -> [String] {
            closet.openingIDs.filter { id in room.opening(id).map { $0.kind != .window } ?? false }
        }

        /// "door-6 and door-7 are no longer in the room", or "door-6 is now a window".
        func lostDoors(of closet: Closet) -> String {
            let gone = closet.openingIDs.filter { room.opening($0) == nil }
            if let window = closet.openingIDs.first(where: { room.opening($0) != nil }), gone.isEmpty {
                return "\(window) is now a window"
            }
            return "\(RoomUpdateText.list(gone)) \(gone.count == 1 ? "is" : "are") no longer in the room"
        }

        /// The doors to try for `house`, its own remaining doors named: those with the plan's added, then the plan's
        /// alone with those the plan does not know, for a door that no longer leads into it.
        func doorSets(for house: Closet, plan: Closet) -> [[String]] {
            let own = house.openingIDs
            let all = own + plan.openingIDs.filter { !own.contains($0) }
            let planned = all.filter { plan.openingIDs.contains($0) || room.opening($0)?.sourceUID == nil }
            return planned == all || planned.isEmpty ? [all] : [all, planned]
        }

        /// The owner's version of `closet` where it stands, with the doors it still has, when the update keeps it: nothing
        /// else may be put there. `nil` for one that takes MagicPlan's shape, is taken out or has no door left.
        func ownersPlace(_ closet: Closet) -> Closet? {
            var placed = closet
            placed.openingIDs = remainingDoors(of: closet)
            guard isOwnersShape(closet) || isGone(closet), !isTakenOut(closet), !placed.openingIDs.isEmpty else {
                return nil
            }
            if let proposal = matches[closet.id] {
                let comparison = ClosetUpdate.comparison(
                    house: closet, plan: proposal.closet, was: previous(of: closet, as: proposal))
                switch comparison {
                case .plansAlone: return nil
                case .both(let byDefault):
                    guard choices.keepOldShape[closet.id] ?? byDefault else { return nil }
                case .same, .ownersAlone: break
                }
            }
            return placed
        }

        /// What is built into `closet`, each that MagicPlan drew and `proposal`'s outline no longer holds at the plan's
        /// place for it, when the plan has it inside. What the owner confirmed or changed stays where it is. Only to see
        /// whether the shape can be taken: the features themselves are settled by `RoomFeatureUpdate`.
        func builtIns(of closet: Closet, movedWith proposal: ClosetProposal) -> [FixedFeature]? {
            guard let features = closet.fixedFeatures, let reading = reading.features[proposal.foundIndex] else {
                return closet.fixedFeatures
            }
            let plans = reading.moved(by: shift).fitted(to: proposal.closet, in: room).proposals.filter {
                $0.placement == .placed
            }
            let space = proposal.closet.space(in: room)
            return features.map { feature in
                guard feature.origin != .annotated, let uid = feature.sourceUID,
                    let plan = plans.first(where: { $0.feature.sourceUID == uid }),
                    FeatureReading.slide(feature.footprint, into: space, upTo: 0) == nil
                else { return feature }
                var feature = feature
                feature.footprint = plan.feature.footprint
                return feature
            }
        }

        /// A drawn closet moved and turned as its first remaining door was, its built-ins with it, and how far its middle
        /// went; `nil` when the door moved no more than `RoomUpdatePlan.unchanged` and turned no more than `unturned`.
        func followed(_ closet: Closet) -> (closet: Closet, distance: Double, doorID: String)? {
            guard let doorID = remainingDoors(of: closet).first, let before = old.opening(doorID),
                let after = room.opening(doorID), let from = before.segment(in: old), let to = after.segment(in: room),
                let fromInward = before.inwardNormal(in: old), let toInward = after.inwardNormal(in: room)
            else { return nil }
            let turned =
                abs(atan2(from.direction.cross(to.direction), from.direction.dot(to.direction))) * 180 / .pi
            guard from.midpoint.distance(to: to.midpoint) > RoomUpdatePlan.unchanged || turned > ClosetUpdate.unturned
            else { return nil }
            let turn = { (vector: Vec2) in
                to.direction * vector.dot(from.direction) + toInward * vector.dot(fromInward)
            }
            var moved = closet
            moved.outline = closet.outline.map { MagicPlanImporter.round(to.midpoint + turn($0 - from.midpoint)) }
            moved.fixedFeatures = closet.fixedFeatures?.map { feature in
                var feature = feature
                feature.footprint.center = to.midpoint + turn(feature.footprint.center - from.midpoint)
                let forward = turn(feature.footprint.forward)
                feature.footprint.yawDegrees = Angle.normalized(atan2(forward.x, forward.z) * 180 / .pi)
                return feature
            }
            let middle = { (corners: [Vec2]) in corners.reduce(Vec2.zero, +) * (1 / Double(max(corners.count, 1))) }
            return (moved, middle(closet.outline).distance(to: middle(moved.outline)), doorID)
        }
    }
}
