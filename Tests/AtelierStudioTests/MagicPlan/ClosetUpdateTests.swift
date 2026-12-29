import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What a room update does with the closets a room has and those new in the plan, through `RoomUpdatePlan.make` (decisions
/// 1457 to 1461). The room is the made-up hall of `ClosetSamples`, its closet behind the east wall.
struct ClosetUpdateTests {
    // MARK: The rooms

    /// The hall as MagicPlan finds it, each opening with a uid unless `uids` is false.
    private func found(
        without gone: Set<String> = [], uids: Bool = true, east: Double = 6, _ change: (inout Room) -> Void = { _ in }
    ) throws -> Room {
        var room = ClosetSamples.hall()
        room.openings.removeAll { gone.contains($0.id) }
        for index in room.openings.indices {
            room.openings[index].origin = .detected
            if uids { room.openings[index].sourceUID = "uid-\(room.openings[index].id)" }
        }
        outline(&room, room.outline.map { Vec2(x: $0.x > 1 ? east : 0, z: $0.z) })
        change(&room)
        return try room.validated()
    }

    private func outline(_ room: inout Room, _ corners: [Vec2]) {
        room.outline = corners
        for index in room.walls.indices {
            room.walls[index].start = corners[index]
            room.walls[index].end = corners[(index + 1) % corners.count]
        }
    }

    private static let uid = "uid-closet"

    /// `hallCloset` between `z` along the wall, `depth` meters deep.
    private func closet(depth: Double = 2, z: ClosedRange<Double> = 0...3, doors: [String]? = nil) -> Closet {
        var closet = ClosetSamples.hallCloset()
        closet.outline = [
            Vec2(x: 6.12, z: z.lowerBound), Vec2(x: 6.12 + depth, z: z.lowerBound),
            Vec2(x: 6.12 + depth, z: z.upperBound), Vec2(x: 6.12, z: z.upperBound),
        ]
        closet.openingIDs = doors ?? closet.openingIDs
        return closet
    }

    /// The house's hall with `shape` as its closet, marked `origin` and with `uid`; one with neither is a drawing.
    private func house(
        origin: ElementOrigin? = .detected, uid: String? = uid, shape: Closet? = nil, in room: Room? = nil
    ) throws -> Room {
        var old = try (room ?? found()).answering(.addCloset(shape ?? closet(), door: nil))
        let last = (old.closets?.count ?? 1) - 1
        old.closets?[last].origin = origin
        old.closets?[last].sourceUID = uid
        return try old.validated()
    }

    /// The plan's `closet` and the earlier plan's `previous`, under the same uid unless `uid` names another.
    private func reading(
        closet: Closet? = nil, previous: Closet? = nil, uid: String = uid, uids: Set<String>? = nil,
        shared: Set<String> = [], ceilingUnconfirmed: Bool = false
    ) -> ClosetReading {
        var reading = ClosetReading.none
        if var closet {
            closet.id = "closet"
            closet.origin = .detected
            closet.sourceUID = uid
            reading.proposals = [
                ClosetProposal(
                    foundIndex: 1, closet: closet, recognized: true, ceilingUnconfirmed: ceilingUnconfirmed, gap: 0.12)
            ]
        }
        reading.uids = uids ?? [uid]
        reading.sharedUIDs = shared
        reading.tellsGone = true
        reading.previous = previous.map { [Self.uid: $0] } ?? [:]
        return reading
    }

    private func plan(
        _ old: Room, from new: Room, reading: ClosetReading = .none, previous: PreviousImport? = nil,
        unconfirmed: [UnconfirmedValue] = [], contents: ClosetContents = [:], unread: [String] = [],
        features: FeatureReading = .none, usedIDs: Set<String> = [], choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        let plan = RoomUpdatePlan.make(
            old: old, oldUnconfirmed: unconfirmed, previous: previous, found: foundRoom(new), reading: features,
            match: RoomUpdateMatch(foundIndex: 0, slug: old.id, how: .sourceUID), usedIDs: usedIDs, closets: reading,
            closetContents: contents, unread: unread, choices: choices)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        return plan
    }

    private func foundRoom(_ room: Room) -> FoundRoom {
        FoundRoom(
            name: room.name, floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: [], room: room,
            log: ExtractionLog(), status: .pending)
    }

    private func canApply(_ plan: RoomUpdatePlan) -> Bool {
        madeUpReview(of: plan).canApply
    }

    /// The review's Closets section.
    private func lines(_ plan: RoomUpdatePlan, contents: ClosetContents = [:], unread: [String] = []) -> [String] {
        RoomUpdateText.closets(madeUpReview(of: plan, contents: contents, variants: ["main"], unread: unread))
    }

    /// Whether the two outlines have the same corners to a tenth of a millimeter, wherever each starts.
    private func same(_ one: [Vec2]?, _ other: [Vec2]) -> Bool {
        guard let one, one.count == other.count else { return false }
        return other.allSatisfy { corner in one.contains { $0.distance(to: corner) < 1e-4 } }
    }

    // MARK: MagicPlan's closet

    @Test func aMovedClosetTakesThePlansShape() throws {
        var named = closet()
        named.name = "Made-up Walk-in"
        let old = try house(shape: named)
        let before = try #require(old.closets?.first)
        let plan = plan(old, from: try found(), reading: reading(closet: closet(depth: 2.3), previous: closet()))
        #expect(plan.closets == [.changed(closetID: "closet-1", from: before)] && plan.closetConflicts.isEmpty)
        let after = try #require(plan.room.closets?.first)
        #expect(same(after.outline, closet(depth: 2.3).outline))
        #expect(after.id == "closet-1" && after.name == "Made-up Walk-in" && after.sourceUID == Self.uid)
        #expect(plan.attachments == [PlannedAttachment(foundIndex: 1, closetID: "closet-1", ceilingUnconfirmed: false)])
    }

    @Test func aClosetInAnotherFrameIsUnchanged() throws {
        func placed(_ room: Room, x: Double) -> Room {
            var room = room
            room.provenance.worldFromRoom = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, 0, 0, 1]
            return room
        }
        let old = placed(try house(), x: 0)
        // The hall 0.1 m longer to the west, so everything of it reads 0.1 m farther east in its own frame.
        let new = placed(try found(east: 6.1), x: -0.1)
        var shifted = closet()
        shifted.outline = shifted.outline.map { $0 + Vec2(x: 0.1, z: 0) }
        let plan = plan(old, from: new, reading: reading(closet: shifted, previous: closet()))
        #expect(plan.closets == [.unchanged(closetID: "closet-1")] && plan.attachments.count == 1)
        #expect(plan.room.closets?.first?.outline == old.closets?.first?.outline)
    }

    @Test func theOwnersShapeStandsWhileThePlanDidNotChange() throws {
        let old = try house(origin: .annotated, shape: closet(depth: 1.5))
        let plan = plan(old, from: try found(), reading: reading(closet: closet(), previous: closet()))
        #expect(plan.closets == [.unchanged(closetID: "closet-1")] && plan.closetConflicts.isEmpty)
        #expect(plan.room.closets == old.closets && plan.attachments.count == 1)
    }

    @Test func twoChangedShapesAreAConflict() throws {
        let old = try house(origin: .annotated, shape: closet(depth: 1.5))
        let reading = reading(closet: closet(depth: 2.3), previous: closet())
        let taken = plan(old, from: try found(), reading: reading)
        let conflict = try #require(taken.closetConflicts.first)
        #expect(taken.closetConflicts.count == 1 && !conflict.keepsOld && !conflict.keepsOldByDefault)
        #expect(conflict.old == old.closets?.first && same(conflict.new.outline, closet(depth: 2.3).outline))
        #expect(same(taken.room.closets?.first?.outline, closet(depth: 2.3).outline))
        let kept = plan(
            old, from: try found(), reading: reading, choices: RoomUpdateChoices(keepOldShape: ["closet-1": true]))
        #expect(kept.closetConflicts.map(\.keepsOld) == [true] && kept.room.closets == old.closets)
        #expect(kept.closets == [.unchanged(closetID: "closet-1")])
    }

    /// Two neighbors, "closet-1" behind door-6 and "closet-2" behind door-7, whose shapes the owner and MagicPlan both
    /// changed. MagicPlan's new shape of each reaches into the house's shape of the other, and the two new ones fit.
    private func neighbors() throws -> (old: Room, reading: ClosetReading) {
        let (first, second) = (closet(z: 1.5...3, doors: ["door-6"]), closet(z: 0...1.5, doors: ["door-7"]))
        var old = try house(origin: .annotated, uid: "uid-1", shape: first)
        old = try house(origin: .annotated, uid: "uid-2", shape: second, in: old)
        // The line between them, nearer the second by the wall and nearer the first at the back.
        let between = [Vec2(x: 6.12, z: 1.42), Vec2(x: 7.12, z: 1.42), Vec2(x: 7.12, z: 1.7), Vec2(x: 8.12, z: 1.7)]
        var (newFirst, newSecond) = (first, second)
        newFirst.outline = between + [Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)]
        newSecond.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0)] + between.reversed()
        var reading = reading(closet: newFirst, uid: "uid-1", uids: ["uid-1", "uid-2"])
        reading.proposals += self.reading(closet: newSecond, uid: "uid-2").proposals
        reading.proposals[1].foundIndex = 2
        reading.previous = [
            "uid-1": closet(depth: 1.8, z: 1.5...3, doors: ["door-6"]),
            "uid-2": closet(depth: 1.8, z: 0...1.5, doors: ["door-7"]),
        ]
        return (old, reading)
    }

    /// Keeping one of the neighbors' shapes keeps the other's too, and taking MagicPlan's again frees both.
    @Test(arguments: ["closet-1", "closet-2"])
    func aShapeKeptOverItsNeighborCanBeGivenBack(id: String) throws {
        let (old, reading) = try neighbors()
        func answered(_ keepsOld: Bool?) throws -> RoomUpdatePlan {
            plan(
                old, from: try found(), reading: reading,
                choices: RoomUpdateChoices(keepOldShape: keepsOld.map { [id: $0] } ?? [:]))
        }
        let taken = try answered(nil)
        #expect(taken.closetConflicts.map(\.closetID) == ["closet-1", "closet-2"])
        #expect(taken.closetConflicts.allSatisfy { !$0.keepsOld })
        for (closet, proposal) in zip(taken.room.closets ?? [], reading.proposals) {
            #expect(same(closet.outline, proposal.closet.outline))
        }
        let kept = try answered(true)
        #expect(kept.closetConflicts.map(\.closetID) == [id] && kept.closetConflicts.map(\.keepsOld) == [true])
        #expect(kept.closetConflicts.first?.keepsOldByDefault == false)
        #expect(kept.room.closets?.map(\.outline) == old.closets?.map(\.outline))
        #expect(kept.closets.contains(.unchanged(closetID: id)), "\(kept.closets)")
        let back = try answered(false)
        #expect(back.closetConflicts == taken.closetConflicts && back.closets == taken.closets)
        #expect(back.room.closets == taken.room.closets)
    }

    /// The command keeps every shape at once (decision 1464). It says nothing of one that MagicPlan's could not replace.
    @Test func aShapeNeitherAnswerChangesIsNoConflict() throws {
        let (old, reading) = try neighbors()
        let all = RoomUpdateChoices(keepOldShape: ["closet-1": true, "closet-2": true])
        let both = plan(old, from: try found(), reading: reading, choices: all)
        #expect(both.closetConflicts.isEmpty && both.room.closets?.map(\.outline) == old.closets?.map(\.outline))
        #expect(RoomUpdateText.whoseStands(both, otherwise: "made-up hint").isEmpty)

        var drawn = try house(origin: .annotated, shape: closet(depth: 1.5, z: 1.5...3, doors: ["door-6"]))
        drawn = try house(origin: .annotated, uid: nil, shape: closet(z: 0...1.45, doors: ["door-7"]), in: drawn)
        let wider = self.reading(
            closet: closet(z: 1...3, doors: ["door-6"]), previous: closet(z: 1.5...3, doors: ["door-6"]))
        let alone = plan(drawn, from: try found(), reading: wider, choices: all)
        #expect(alone.closetConflicts.isEmpty && alone.room.closets == drawn.closets)
        #expect(RoomUpdateText.whoseStands(alone, otherwise: "made-up hint").isEmpty)
    }

    @Test func withNoPreviousPlanTheOwnersShapeIsChecked() throws {
        let edited = try house(origin: .annotated)
        let kept = plan(edited, from: try found(), reading: reading(closet: closet(depth: 2.3)))
        #expect(
            kept.closetConflicts.map(\.keepsOldByDefault) == [true] && kept.closetConflicts.map(\.keepsOld) == [true])
        #expect(kept.room.closets == edited.closets)
        let taken = plan(try house(), from: try found(), reading: reading(closet: closet(depth: 2.3)))
        #expect(taken.closetConflicts.isEmpty)
        #expect(same(taken.room.closets?.first?.outline, closet(depth: 2.3).outline))
    }

    @Test func aRenameAloneIsNotAnEditedShape() throws {
        var renamed = closet()
        renamed.name = "Linens"
        var labeled = closet()
        labeled.name = "Made-up Closet"
        var moved = closet(depth: 2.3)
        moved.name = "Made-up Closet"
        let old = try house(origin: .annotated, shape: renamed)
        let plan = plan(old, from: try found(), reading: reading(closet: moved, previous: labeled))
        #expect(plan.closetConflicts.isEmpty && plan.room.closets?.first?.name == "Linens")
        #expect(same(plan.room.closets?.first?.outline, moved.outline))
    }

    /// A name still MagicPlan's earlier label follows its new one.
    @Test func aNameTheOwnerNeverChangedFollowsThePlan() throws {
        var before = closet()
        before.name = "Made-up Closet"
        var after = closet()
        after.name = "Made-up Pantry"
        let old = try house(shape: before)
        let plan = plan(old, from: try found(), reading: reading(closet: after, previous: before))
        #expect(plan.room.closets?.first?.name == "Made-up Pantry")
        #expect(plan.closets == [.changed(closetID: "closet-1", from: try #require(old.closets?.first))])
    }

    @Test func aDefaultCeilingIsNotOfferedOverAMeasuredOne() throws {
        var raised = closet()
        raised.ceilingHeight = 2.6
        let reading = reading(closet: raised, previous: closet(), ceilingUnconfirmed: true)
        let measured = plan(try house(), from: try found(), reading: reading)
        #expect(measured.room.closets?.first?.ceilingHeight == 2.44 && measured.conflicts.isEmpty)
        #expect(measured.closets == [.unchanged(closetID: "closet-1")])
        #expect(measured.attachments.map(\.ceilingUnconfirmed) == [false])
        // One never measured follows the plan and is still to measure.
        let unmeasured = plan(
            try house(), from: try found(), reading: reading, unconfirmed: [.closetCeiling(closetID: "closet-1")])
        #expect(unmeasured.room.closets?.first?.ceilingHeight == 2.6 && unmeasured.conflicts.isEmpty)
        #expect(unmeasured.attachments.map(\.ceilingUnconfirmed) == [true])
    }

    /// A closet no record names came with an update whose record was not saved. One a record names, with nothing left
    /// to measure, has been measured.
    @Test func aCeilingNoRecordNamesIsStillAskedFor() throws {
        var reading = reading(closet: closet(), ceilingUnconfirmed: true)
        #expect(
            plan(try house(), from: try found(), reading: reading).attachments.map(\.ceilingUnconfirmed) == [true])
        reading.attached = ["closet-1"]
        #expect(
            plan(try house(), from: try found(), reading: reading).attachments.map(\.ceilingUnconfirmed) == [false])
    }

    @Test func aMeasuredCeilingAndAChangedPlanConflict() throws {
        var raised = closet()
        raised.ceilingHeight = 2.6
        var was = closet()
        was.ceilingHeight = 2.5
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        let taken = plan(try house(), from: try found(), reading: reading(closet: raised, previous: was))
        #expect(
            taken.conflicts == [
                ValueConflict(value: value, old: 2.44, new: 2.6, keepsOld: false, keepsOldByDefault: false)
            ])
        #expect(taken.room.closets?.first?.ceilingHeight == 2.6)
        // No earlier number to compare: the owner's is checked.
        let kept = plan(try house(), from: try found(), reading: reading(closet: raised))
        #expect(kept.conflicts.map(\.keepsOldByDefault) == [true])
        #expect(kept.room.closets?.first?.ceilingHeight == 2.44)
    }

    @Test func aPlanCeilingBelowItsDoorsIsNotTaken() throws {
        var low = closet(depth: 2.3)
        low.ceilingHeight = 1.93
        let old = try house()
        let plan = plan(old, from: try found(), reading: reading(closet: low, previous: closet()))
        guard case .kept("closet-1", let why) = plan.closets.first else {
            Issue.record("not kept: \(plan.closets)")
            return
        }
        #expect(why.hasPrefix("MagicPlan's ceiling is 6′ 4″, below the top of opening 'door-6'"), "\(why)")
        #expect(plan.room.closets == old.closets && plan.conflicts.isEmpty)
    }

    /// With its ceiling unusable the whole of the house's version stays, so the shapes are no choice either way.
    @Test(arguments: [nil, false, true])
    func aPlanCeilingThatCannotBeUsedLeavesNoShapeToChoose(keepsOld: Bool?) throws {
        var low = closet(depth: 2.3)
        low.ceilingHeight = 1.93
        let old = try house(origin: .annotated, shape: closet(depth: 1.5))
        let plan = plan(
            old, from: try found(), reading: reading(closet: low, previous: closet()),
            choices: RoomUpdateChoices(keepOldShape: keepsOld.map { ["closet-1": $0] } ?? [:]))
        guard case .kept("closet-1", _) = plan.closets.first else {
            Issue.record("not kept: \(plan.closets)")
            return
        }
        #expect(plan.closetConflicts.isEmpty && plan.room.closets == old.closets)
    }

    /// The ceiling that a door of MagicPlan's rises above is the owner's, and is not called MagicPlan's.
    @Test func aPlanDoorAboveTheOwnersCeilingBlamesThatCeiling() throws {
        func tall(_ room: inout Room) {
            for index in room.openings.indices where room.openings[index].id == "door-7" {
                room.openings[index].height = 2.3
            }
        }
        var low = closet(z: 1.5...3, doors: ["door-6"])
        low.ceilingHeight = 2.1
        let old = try house(shape: low, in: try found(tall))
        let plan = plan(
            old, from: try found(tall),
            reading: reading(closet: closet(), previous: closet(z: 1.5...3, doors: ["door-6"])))
        guard case .kept("closet-1", let why) = plan.closets.first else {
            Issue.record("not kept: \(plan.closets)")
            return
        }
        #expect(why.hasPrefix("its ceiling is 6′ 10½″, below the top of opening 'door-7'"), "\(why)")
        #expect(plan.room.closets == old.closets && plan.conflicts.isEmpty)
    }

    /// Whichever of the two closets comes first in the room.
    @Test(arguments: [false, true])
    func aPlanShapeThatDoesNotFitLeavesTheClosetAsItWas(drawnFirst: Bool) throws {
        var old = try house(shape: closet(z: 1.5...3, doors: ["door-6"]))
        old = try house(origin: .annotated, uid: nil, shape: closet(z: 0...1.45, doors: ["door-7"]), in: old)
        if drawnFirst { old.closets?.reverse() }
        let wider = closet(z: 1...3, doors: ["door-6"])
        let plan = plan(
            old, from: try found(),
            reading: reading(closet: wider, previous: closet(z: 1.5...3, doors: ["door-6"])))
        #expect(plan.room.closets == old.closets && plan.closetConflicts.isEmpty)
        #expect(plan.closets.contains(.unchanged(closetID: "closet-2")))
        let why = plan.closets.compactMap { if case .kept("closet-1", let why) = $0 { why } else { nil } }
        #expect(why.count == 1 && why[0].hasPrefix("MagicPlan's outline reaches into closet 'closet-2'"), "\(why)")
        #expect(lines(plan) == ["unchanged: closet-2", "closet-1: kept as it was: \(why.first ?? "")"])
    }

    @Test func aPlanDoorThatIsTheMainEntryIsNotTaken() throws {
        var old = try house(shape: closet(z: 1.5...3, doors: ["door-6"]))
        old.mainEntryID = "door-7"
        let plan = plan(
            old, from: try found(),
            reading: reading(closet: closet(), previous: closet(z: 1.5...3, doors: ["door-6"])))
        #expect(
            plan.closets == [
                .kept(
                    closetID: "closet-1", why: "MagicPlan's doors into it include door-7, the room's main entry")
            ])
        #expect(plan.room.mainEntryID == "door-7" && plan.room.closets == old.closets)
    }

    /// The owner's shape cannot take a door the plan adds; the choice between the two shapes stays.
    @Test func aPlanDoorTheOwnersShapeCannotHoldIsLeftOut() throws {
        let old = try house(origin: .annotated, shape: closet(depth: 1.5, z: 1.5...3, doors: ["door-6"]))
        let plan = plan(
            old, from: try found(),
            reading: reading(closet: closet(), previous: closet(z: 1.5...3, doors: ["door-6"])),
            choices: RoomUpdateChoices(keepOldShape: ["closet-1": true]))
        let why = "MagicPlan's doors into it do not fit your version of it"
        #expect(plan.closets == [.kept(closetID: "closet-1", why: why)])
        #expect(plan.room.closets == old.closets && plan.closetConflicts.map(\.keepsOld) == [true])
        #expect(plan.room.opening("door-7")?.kind == .door)
    }

    /// The house's closet, its doors and its ceiling low, and the plan's hall with one taller door in place of the two.
    private func underATallerDoor() throws -> (old: Room, new: Room) {
        let low = try found { room in
            for index in room.openings.indices where room.openings[index].id != "door-1" {
                room.openings[index].height = 1.9
            }
        }
        var shape = closet()
        shape.ceilingHeight = 1.95
        let new = try found(without: ["door-6", "door-7"]) { room in
            room.openings.append(
                Opening(
                    id: "door-8", kind: .door, wallID: "wall-2", offset: 1.15, width: 0.7, sillHeight: 0, height: 2.03,
                    origin: .detected, sourceUID: "uid-door-8"))
        }
        return (try house(shape: shape, in: low), new)
    }

    /// The closet's doors were low and so is its ceiling. The plan has one taller door in their place and a higher
    /// ceiling, and no earlier plan says which of the two changed, or the earlier one says the owner did. The owner's is
    /// kept and the new door rises above it, so the update stops until the owner chooses.
    @Test(arguments: [
        (2, "MagicPlan's doors into it do not fit your version of it", false),
        (2.2, "its ceiling is \(Length.feetAndInches(1.95)), below the top of opening 'door-8'", false),
        (2, "MagicPlan's doors into it do not fit your version of it", true),
    ])
    func aCeilingThatCostsAClosetItsPlaceMayTakeThePlans(depth: Double, reason: String, hadEarlier: Bool) throws {
        let (old, new) = try underATallerDoor()
        let reading = reading(
            closet: closet(depth: depth, doors: ["door-8"]), previous: hadEarlier ? closet() : nil)
        let blocked = plan(old, from: new, reading: reading)
        guard case .blocked("closet-1", let why)? = blocked.closets.first, blocked.closets.count == 1 else {
            Issue.record("not blocked: \(blocked.closets)")
            return
        }
        #expect(why.hasPrefix(reason) && blocked.room.closets == nil && !canApply(blocked), "\(why)")
        #expect(blocked.hasLiveConflicts("closet-1") && blocked.conflicts.map(\.keepsOldByDefault) == [true])
        let feet = Length.feetAndInches
        #expect(
            lines(blocked) == [
                "closet-1, whose ceiling may be yours, has no place in the updated room: \(why). Remove it or take "
                    + "MagicPlan's ceiling to update the room.",
                "closet-1's ceiling: yours \(feet(1.95)), MagicPlan's \(feet(2.44))",
            ])
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        let taken = plan(old, from: new, reading: reading, choices: RoomUpdateChoices(keepOld: [value: false]))
        #expect(taken.closets == [.changed(closetID: "closet-1", from: try #require(old.closets?.first))])
        #expect(taken.room.closets?.first?.ceilingHeight == 2.44)
        #expect(lines(taken).last?.hasSuffix(" (MagicPlan's kept)") == true, "\(lines(taken))")
        let removed = plan(
            old, from: new, reading: reading, choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(removed.closets == [.removed(closetID: "closet-1")] && canApply(removed))
    }

    /// MagicPlan has no ceiling of its own for the closet, so there is none to offer: the measured one costs the closet its
    /// place, and it is dropped and named.
    @Test func aMeasuredCeilingUnderADefaultOneStillCostsAClosetItsPlace() throws {
        let (old, new) = try underATallerDoor()
        let plan = plan(
            old, from: new, reading: reading(closet: closet(doors: ["door-8"]), ceilingUnconfirmed: true))
        let why = "MagicPlan's doors into it do not fit your version of it"
        #expect(plan.closets == [.dropped(closetID: "closet-1", why: why)])
        #expect(plan.conflicts.isEmpty && canApply(plan))
        #expect(lines(plan) == ["closet-1 will be removed: \(why)"])
    }

    /// MagicPlan's lower ceiling clears the closet's own door and not the one the plan adds, so none of its version is
    /// used, whichever is chosen.
    @Test(arguments: [nil, true, false])
    func aCeilingBelowADoorThePlanAddsIsNotAskedAbout(keepsOld: Bool?) throws {
        let new = try found { room in
            for index in room.openings.indices where room.openings[index].id == "door-6" {
                room.openings[index].height = 1.9
            }
        }
        let old = try house(shape: closet(doors: ["door-6"]), in: new)
        var lower = closet()
        lower.ceilingHeight = 2.0
        let plan = plan(
            old, from: new, reading: reading(closet: lower, previous: closet(doors: ["door-6"])),
            choices: RoomUpdateChoices(
                keepOld: keepsOld.map { [.closetCeiling(closetID: "closet-1"): $0] } ?? [:]))
        guard case .kept("closet-1", _)? = plan.closets.first else {
            Issue.record("not kept: \(plan.closets)")
            return
        }
        #expect(plan.conflicts.isEmpty && plan.room.closets?.first?.ceilingHeight == 2.44)
        #expect(plan.room.closets?.first?.openingIDs == ["door-6"])
    }

    /// The hall's wall is now in front of the closet's place in both plans, so a new ceiling is no way out and is not
    /// asked about.
    @Test func aCeilingThatGivesNoPlaceIsNotAskedAbout() throws {
        var lower = closet()
        lower.ceilingHeight = 2.3
        let plan = plan(try house(), from: try found(east: 6.5), reading: reading(closet: lower))
        #expect(plan.closets == [.dropped(closetID: "closet-1", why: "it no longer fits behind its wall")])
        #expect(plan.conflicts.isEmpty && canApply(plan))
    }

    /// The owner's shape has no place where the wall is now and the plan's has: the owner may choose it.
    @Test func anOwnersShapeWithNoPlaceMayTakeThePlans() throws {
        let old = try house(origin: .annotated, shape: closet(depth: 1.5))
        let new = try found(east: 6.5)
        var moved = closet()
        moved.outline = moved.outline.map { $0 + Vec2(x: 0.5, z: 0) }
        // MagicPlan had the closet there already; only the hall's wall moved.
        let reading = reading(closet: moved, previous: moved)
        let blocked = plan(old, from: new, reading: reading)
        #expect(blocked.closetConflicts.map(\.keepsOldByDefault) == [true])
        #expect(
            blocked.closets == [.blocked(closetID: "closet-1", why: "it no longer fits behind its wall")])
        #expect(blocked.attachments.isEmpty)
        // Removing it is not the only way out.
        let line =
            "closet-1, whose shape may be yours, no longer fits behind its wall. Remove it or take MagicPlan's shape to "
            + "update the room."
        #expect(lines(blocked).first == line, "\(lines(blocked))")
        #expect(blocked.hasLiveConflicts("closet-1"))
        let away = ", \(Length.feetAndInches(0.5)) away"
        #expect(lines(blocked).count == 2 && lines(blocked).last?.hasSuffix(away) == true, "\(lines(blocked))")
        let taken = plan(
            old, from: new, reading: reading, choices: RoomUpdateChoices(keepOldShape: ["closet-1": false]))
        #expect(taken.blockedClosets.isEmpty && same(taken.room.closets?.first?.outline, moved.outline))
    }

    @Test func aRedrawnClosetKeepsItsIDAndItems() throws {
        let old = try house()
        let plan = plan(
            old, from: try found(),
            reading: reading(closet: closet(depth: 2.3), previous: closet(), uid: "uid-redrawn"),
            contents: ["closet-1": ["main": ["dresser-1"]]])
        #expect(plan.closets == [.changed(closetID: "closet-1", from: try #require(old.closets?.first))])
        #expect(plan.room.closets?.map(\.id) == ["closet-1"] && plan.room.closets?.first?.sourceUID == "uid-redrawn")
        #expect(plan.dropped.isEmpty)
    }

    /// Behind new doors, where only its place says it is the same closet.
    @Test func aRedrawnClosetBehindANewDoorIsMatchedByItsPlace() throws {
        let new = try found(without: ["door-6", "door-7"]) { room in
            room.openings.append(
                Opening(
                    id: "door-9", kind: .door, wallID: "wall-2", offset: 1, width: 0.8, sillHeight: 0, height: 2.03,
                    origin: .detected, sourceUID: "uid-new-door"))
        }
        let plan = plan(
            try house(), from: new,
            reading: reading(closet: closet(depth: 2.3, doors: ["door-9"]), previous: closet(), uid: "uid-redrawn"))
        let door = try #require(plan.room.openings.first { $0.sourceUID == "uid-new-door" })
        #expect(plan.room.closets?.map(\.openingIDs) == [[door.id]] && door.kind == .closetDoor)
        #expect(plan.openings.contains(.added(openingID: door.id, kind: .closetDoor, needsSwing: true)))
    }

    @Test func aSharedUIDMatchesNothing() throws {
        let old = try house()
        let plan = plan(
            old, from: try found(),
            reading: reading(closet: closet(depth: 2.3), previous: closet(), shared: [Self.uid]))
        #expect(plan.closets == [.unchanged(closetID: "closet-1")] && plan.room.closets == old.closets)
        #expect(plan.attachments.isEmpty)
    }

    @Test func twoClosetsWithOneUIDMatchNothing() throws {
        var old = try found().answering(.addCloset(closet(z: 1.5...3, doors: ["door-6"]), door: nil))
            .answering(.addCloset(closet(z: 0...1.45, doors: ["door-7"]), door: nil))
        for index in 0..<2 {
            old.closets?[index].origin = .detected
            old.closets?[index].sourceUID = Self.uid
        }
        let plan = plan(
            old, from: try found(),
            reading: reading(
                closet: closet(depth: 2.3, z: 1.5...3, doors: ["door-6"]),
                previous: closet(z: 1.5...3, doors: ["door-6"])))
        #expect(plan.closets == [.unchanged(closetID: "closet-1"), .unchanged(closetID: "closet-2")])
        #expect(plan.room.closets == old.closets && plan.attachments.isEmpty)
    }

    @Test func aDetectedClosetWithoutAUIDIsMatchedByItsOutline() throws {
        let plan = plan(try house(uid: nil), from: try found(), reading: reading(closet: closet()))
        #expect(plan.closets == [.unchanged(closetID: "closet-1")])
        #expect(plan.room.closets?.first?.sourceUID == Self.uid && plan.attachments.count == 1)
    }

    @Test func aClosetKeepsTheDoorsItHas() throws {
        let plan = plan(
            try house(), from: try found(without: ["door-6"]),
            reading: reading(closet: closet(doors: ["door-7"]), previous: closet()))
        #expect(plan.room.closets?.first?.openingIDs == ["door-7"])
        #expect(plan.room.opening("door-7")?.kind == .closetDoor)
        #expect(lines(plan) == ["closet-1: door-6 is gone; it keeps door-7"])
    }

    // MARK: The owner's drawing

    /// The hall with one east door, `door-6`, and the owner's closet behind it.
    private func drawn() throws -> Room {
        try house(
            origin: .annotated, uid: nil, shape: closet(z: 1.3...3, doors: ["door-6"]),
            in: try found(without: ["door-7"]))
    }

    @Test func aDrawnClosetMovesWithItsDoor() throws {
        let old = try drawn()
        let new = try found(without: ["door-7"]) { room in
            for index in room.openings.indices where room.openings[index].id == "door-6" {
                room.openings[index].offset += 0.4
            }
        }
        let plan = plan(old, from: new)
        guard case .movedWithDoor("closet-1", let distance) = plan.closets.first else {
            Issue.record("not moved: \(plan.closets)")
            return
        }
        #expect(abs(distance - 0.4) < 0.001)
        let outline = try #require(old.closets?.first?.outline)
        #expect(same(plan.room.closets?.first?.outline, outline.map { $0 + Vec2(x: 0, z: -0.4) }))
    }

    @Test func aDrawnClosetTurnsWithItsWall() throws {
        let old = try drawn()
        let lean = 1.5 * tan(3 * Double.pi / 180)
        let new = try found(without: ["door-7"]) { room in
            outline(&room, [Vec2(x: 0, z: 3), Vec2(x: 6 - lean, z: 3), Vec2(x: 6 + lean, z: 0), Vec2(x: 0, z: 0)])
        }
        let plan = plan(old, from: new)
        func distances(_ room: Room) throws -> [[Double]] {
            let door = try #require(room.opening("door-6")?.segment(in: room))
            let corners = try #require(room.closets?.first?.outline)
            return corners.map { [$0.distance(to: door.a), $0.distance(to: door.b)] }.sorted { $0[0] < $1[0] }
        }
        guard case .movedWithDoor = plan.closets.first else {
            Issue.record("not moved: \(plan.closets)")
            return
        }
        for (before, after) in zip(try distances(old), try distances(plan.room)) {
            #expect(zip(before, after).allSatisfy { abs($0 - $1) < 0.001 }, "\(before) \(after)")
        }
        #expect(lines(plan).count == 1 && lines(plan)[0].hasSuffix(" with door-6"), "\(lines(plan))")
    }

    /// Moved with its door it would stand on the owner's other closet, so it stays where it still fits.
    @Test func aDrawnClosetThatCannotFollowItsDoorStays() throws {
        var old = try house(origin: .annotated, uid: nil, shape: closet(z: 1.5...3, doors: ["door-6"]))
        old = try house(origin: .annotated, uid: nil, shape: closet(z: 0...1.45, doors: ["door-7"]), in: old)
        let new = try found { room in
            for index in room.openings.indices where room.openings[index].id == "door-6" {
                room.openings[index].offset += 0.1
            }
        }
        let plan = plan(old, from: new)
        #expect(plan.room.closets == old.closets)
        #expect(
            plan.closets == [
                .kept(
                    closetID: "closet-1",
                    why: "it would not fit if it moved with door-6"),
                .unchanged(closetID: "closet-2"),
            ])
    }

    /// The drawing would follow its door onto the owner's other closet, so it stays, and no closet of the plan that comes
    /// before it takes the place it stays in.
    @Test func thePlaceADrawnClosetStaysInIsKeptForIt() throws {
        // Three doors 0.7 m wide in the east wall, `moved` meters nearer its start for the middle one.
        func threeDoors(moved: Double = 0) throws -> Room {
            try found(without: ["door-6", "door-7"]) { room in
                room.openings += [("door-6", 0.2), ("door-7", 1.1 - moved), ("door-8", 2.0)].map { id, offset in
                    Opening(
                        id: id, kind: .door, wallID: "wall-2", offset: offset, width: 0.7, sillHeight: 0, height: 2.03,
                        origin: .detected, sourceUID: "uid-\(id)")
                }
            }
        }
        let planned = closet(z: 0.2...1.05, doors: ["door-8"])
        var old = try house(shape: planned, in: try threeDoors())
        for drawing in [closet(z: 1.1...2, doors: ["door-7"]), closet(z: 2.05...2.9, doors: ["door-6"])] {
            old = try house(origin: .annotated, uid: nil, shape: drawing, in: old)
        }
        let plan = plan(
            old, from: try threeDoors(moved: 0.1),
            reading: reading(closet: closet(z: 0.2...1.15, doors: ["door-8"]), previous: planned))
        #expect(plan.room.closets == old.closets)
        #expect(
            plan.closets == [
                .kept(
                    closetID: "closet-1",
                    why: "MagicPlan's outline reaches into closet 'closet-2'"),
                .kept(
                    closetID: "closet-2", why: "it would not fit if it moved with door-7"),
                .unchanged(closetID: "closet-3"),
            ])
    }

    // MARK: What the owner added by hand

    /// The hall without its east doors and with a closet and its door added on `wallID`, 1 m along it.
    private func handAdded(on wallID: String, _ outline: [Vec2]) throws -> Room {
        let shape = Closet(id: "closet-1", outline: outline, ceilingHeight: 2.44, openingIDs: [])
        return try found(without: ["door-6", "door-7"]).answering(
            .addCloset(shape, door: NewClosetDoor(wallID: wallID, offset: 1, width: 0.8, height: 2.03)))
    }

    private func imported(_ room: Room, sharesIDs: Bool = true) -> PreviousImport {
        PreviousImport(room: room, sharesIDs: sharesIDs)
    }

    @Test(arguments: [true, false])
    func aHandAddedDoorAndItsClosetSurviveAnUpdate(sharesIDs: Bool) throws {
        let old = try handAdded(
            on: "wall-1", [Vec2(x: 0.8, z: 3.12), Vec2(x: 2, z: 3.12), Vec2(x: 2, z: 3.73), Vec2(x: 0.8, z: 3.73)])
        let door = try #require(old.openings.last)
        #expect(door.sourceUID == nil && door.origin == .annotated)
        let new = try found(without: ["door-6", "door-7"])
        let plan = plan(old, from: new, previous: imported(new, sharesIDs: sharesIDs))
        #expect(plan.room.opening(door.id) == door && plan.openings.isEmpty)
        #expect(plan.closets == [.unchanged(closetID: "closet-1")] && plan.room.closets == old.closets)
        #expect(plan.openingAgreement == OpeningAgreement(agree: 1, removed: 0, disagree: 0))
    }

    /// The east wall 0.1 m out and starting 0.1 m earlier: the door stays where it was along it, at a new offset.
    @Test func aHandAddedDoorGoesWithItsWall() throws {
        let old = try handAdded(
            on: "wall-2", [Vec2(x: 6.12, z: 1), Vec2(x: 6.73, z: 1), Vec2(x: 6.73, z: 2.2), Vec2(x: 6.12, z: 2.2)])
        let door = try #require(old.openings.last)
        let new = try found(without: ["door-6", "door-7"]) { room in
            outline(&room, [Vec2(x: 0, z: 3.1), Vec2(x: 6.1, z: 3.1), Vec2(x: 6.1, z: 0), Vec2(x: 0, z: 0)])
        }
        let plan = plan(old, from: new, previous: imported(try found(without: ["door-6", "door-7"])))
        let kept = try #require(plan.room.opening(door.id))
        #expect(kept.wallID == "wall-2" && abs(kept.offset - 1.1) < 1e-6)
        #expect(plan.openings.count == 1)
        guard case .moved(door.id, let by) = plan.openings.first else {
            Issue.record("not moved: \(plan.openings)")
            return
        }
        #expect(abs(by - 0.1) < 1e-6)
        guard case .movedWithDoor("closet-1", let distance) = plan.closets.first else {
            Issue.record("not moved: \(plan.closets)")
            return
        }
        let outline = try #require(old.closets?.first?.outline)
        #expect(abs(distance - 0.1) < 1e-4)
        #expect(same(plan.room.closets?.first?.outline, outline.map { $0 + Vec2(x: 0.1, z: 0) }))
    }

    @Test func aHandAddedDoorWhoseWallIsGoneBlocks() throws {
        let old = try handAdded(
            on: "wall-2", [Vec2(x: 6.12, z: 1), Vec2(x: 6.73, z: 1), Vec2(x: 6.73, z: 2.2), Vec2(x: 6.12, z: 2.2)])
        let door = try #require(old.openings.last)
        let previous = imported(try found(without: ["door-6", "door-7"]))
        // The east wall half a meter out is another wall, and no uid ties the door to it.
        let new = try found(without: ["door-6", "door-7"], east: 6.5)
        let blocked = plan(old, from: new, previous: previous)
        #expect(blocked.closets == [.blocked(closetID: "closet-1", why: "\(door.id) is no longer in the room")])
        #expect(!canApply(blocked) && blocked.room.closets == nil)
        #expect(
            RoomUpdateText.openings(blocked).contains(
                "\(door.id), on the right wall: removed (its wall, wall-2, is gone)"),
            "\(RoomUpdateText.openings(blocked))")
        let removed = plan(
            old, from: new, previous: previous, choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(removed.closets == [.removed(closetID: "closet-1")])
        #expect(canApply(removed) && removed.room.closets == nil)
        #expect(lines(removed) == ["closet-1 has no place in the updated room and will be removed"])
    }

    /// The hall with a passage the owner added on the south wall, its main entry.
    private func withPassage() throws -> Room {
        try found()
            .answering(.addWayIn(kind: .passage, wallID: "wall-1", offset: 1, width: 0.9, height: 2))
            .answering(.mainEntry(openingID: "passage-1"))
    }

    @Test func aHandAddedPassageSurvivesAnUpdate() throws {
        let old = try withPassage()
        let plan = plan(old, from: try found(), previous: imported(try found()))
        #expect(plan.room.opening("passage-1") == old.opening("passage-1") && plan.openings.isEmpty)
        #expect(plan.room.mainEntryID == "passage-1" && plan.carried.contains("the main entry"))
    }

    /// What the owner said of a hand-added door stays with it.
    @Test func aHandAddedDoorKeepsItsSwingGlassAndCovering() throws {
        let covering = OpeningCovering(openingID: "door-2", covering: WindowCovering(type: .roller, source: .hex))
        let old = try found()
            .answering(.addWayIn(kind: .door, wallID: "wall-1", offset: 1, width: 0.9, height: 2))
            .answering(.door(openingID: "door-2", kind: .door, swing: DoorSwing(style: .sliding)))
            .answering(.glazed(openingID: "door-2", glazed: true))
            .answering(.coverings([covering]))
        let plan = plan(old, from: try found(), previous: imported(try found()))
        #expect(plan.room.opening("door-2") == old.opening("door-2") && plan.room.coverings == old.coverings)
        #expect(plan.room.coverings?.count == 1)
        for answer in ["door-2's swing", "door-2's glass", "door-2's covering"] {
            #expect(plan.carried.contains(answer), "\(plan.carried)")
        }
    }

    @Test func aHandAddedDoorWithNoPlaceIsNamedAsRemoved() throws {
        let new = try found { room in
            room.openings.append(
                Opening(
                    id: "window-1", kind: .window, wallID: "wall-1", offset: 1.2, width: 1, sillHeight: 0.9, height: 1,
                    origin: .detected, sourceUID: "uid-window-1"))
        }
        let plan = plan(try withPassage(), from: new, previous: imported(try found()))
        #expect(plan.room.opening("passage-1") == nil && plan.room.mainEntryID == nil)
        #expect(
            plan.openings.contains(
                .removed(openingID: "passage-1", kind: .passage, why: "window-1 is there now")))
        #expect(
            RoomUpdateText.openings(plan).contains {
                $0.hasPrefix("passage-1, on the ") && $0.hasSuffix(" wall: removed (window-1 is there now)")
            })
        #expect(plan.openingAgreement.removed == 1)
    }

    /// Answering how a door of a room imported before uids moves leaves it `annotated` with no uid, as a hand-added one
    /// is.
    @Test func anAnsweredDoorOfARoomWithoutUIDsIsStillRemoved() throws {
        let importedRoom = try found(uids: false)
        let old = try importedRoom.answering(
            .door(openingID: "door-6", kind: .door, swing: DoorSwing(style: .sliding)))
        #expect(old.opening("door-6")?.origin == .annotated)
        let new = try found(without: ["door-6"])
        for previous in [imported(importedRoom), imported(importedRoom, sharesIDs: false), nil] {
            let plan = plan(old, from: new, previous: previous)
            #expect(plan.room.opening("door-6") == nil)
            #expect(plan.openings.contains(.removed(openingID: "door-6", kind: .door)))
        }
    }

    // MARK: New closets

    /// `closet()`, new in the plan as room 1, with the uid `uid-closet`.
    private func offering(_ shape: Closet? = nil, _ change: (inout ClosetReading) -> Void = { _ in }) -> ClosetReading {
        var reading = reading(closet: shape ?? closet())
        change(&reading)
        return reading
    }

    private func why(_ plan: RoomUpdatePlan) -> String? {
        if case .refused(1, let why) = plan.closets.last { why } else { nil }
    }

    @Test func aNewClosetIsAdded() throws {
        var named = closet()
        named.name = "Made-up Pantry"
        var reading = offering(named)
        reading.proposals[0].ceilingUnconfirmed = true
        let plan = plan(try found(), from: try found(), reading: reading)
        #expect(plan.closets == [.added(closetID: "closet-1", foundIndex: 1)])
        let added = try #require(plan.room.closets?.first)
        #expect(added.id == "closet-1" && added.origin == .detected && added.sourceUID == Self.uid)
        #expect(same(added.outline, named.outline) && plan.room.schemaVersion == 10)
        #expect(plan.room.opening("door-6")?.kind == .closetDoor && plan.room.opening("door-7")?.kind == .closetDoor)
        // MagicPlan had no ceiling of its own for it, and nobody has measured it.
        #expect(plan.attachments == [PlannedAttachment(foundIndex: 1, closetID: "closet-1", ceilingUnconfirmed: true)])
        #expect(plan.closetProposals[1]?.name == "Made-up Pantry" && !plan.leavesNoWayIn)
        let size = ClosetText.size(added, in: plan.room)
        #expect(lines(plan) == ["Made-up Pantry · \(size) · door-6, door-7: will be added as closet-1"])
    }

    @Test func anUncheckedNewClosetStaysOut() throws {
        let plan = plan(
            try found(), from: try found(), reading: offering(), choices: RoomUpdateChoices(closets: [1: false]))
        #expect(plan.closets == [.offered(foundIndex: 1, reason: nil)])
        #expect(plan.room.closets == nil && plan.attachments.isEmpty && plan.closetProposals.keys.elementsEqual([1]))
        #expect(plan.room.opening("door-6")?.kind == .door && plan.room.opening("door-7")?.kind == .door)
    }

    @Test func aClosetLeftOutBeforeStartsUnchecked() throws {
        let reading = offering { $0.offered = [Self.uid] }
        let left = plan(try found(), from: try found(), reading: reading)
        let note = "an earlier plan had it and this room does not"
        #expect(left.closets == [.offered(foundIndex: 1, reason: .hadEarlier)])
        #expect(lines(left).first?.hasSuffix(" · door-6, door-7: not chosen; \(note)") == true, "\(lines(left))")
        #expect(left.room.closets == nil)
        let chosen = plan(
            try found(), from: try found(), reading: reading, choices: RoomUpdateChoices(closets: [1: true]))
        #expect(chosen.closets == [.added(closetID: "closet-1", foundIndex: 1)])
    }

    /// The command adds it with its flag, but not one that is a room of its own too, and names it without.
    @Test func aClosetLeftOutBeforeCanBeBroughtIn() throws {
        func plan(_ choices: RoomUpdateChoices, ownRooms: [String: String] = [:]) throws -> RoomUpdatePlan {
            let reading = offering {
                $0.offered = [Self.uid]
                $0.ownRooms = ownRooms
            }
            return self.plan(try found(), from: try found(), reading: reading, choices: choices)
        }
        let bringing = RoomUpdateChoices(bringsClosetsLeftOut: true)
        #expect(try plan(bringing).closets == [.added(closetID: "closet-1", foundIndex: 1)])
        #expect(
            try plan(bringing, ownRooms: [Self.uid: "Made-up Den"]).closets
                == [.offered(foundIndex: 1, reason: .ownRoom(name: "Made-up Den"))])
        let leaving = try plan(RoomUpdateChoices(bringsClosets: false, bringsClosetsLeftOut: true))
        #expect(leaving.closets == [.offered(foundIndex: 1, reason: .hadEarlier)])
        #expect(RoomUpdateText.leftClosets(leaving) == "add a new closet behind door-6 and door-7")
    }

    @Test func aClosetThatIsARoomOfItsOwnStartsUnchecked() throws {
        let plan = plan(
            try found(), from: try found(), reading: offering { $0.ownRooms = [Self.uid: "Made-up Pantry"] })
        #expect(
            plan.closets == [.offered(foundIndex: 1, reason: .ownRoom(name: "Made-up Pantry"))])
        #expect(plan.room.closets == nil)
        #expect(lines(plan).first?.hasSuffix("; it is a room of its own in the house, Made-up Pantry") == true)
    }

    private func closetFeature(_ id: String, x: Double, uid: String? = nil) -> FixedFeature {
        FixedFeature(
            id: id, kind: .closet,
            footprint: OrientedBox(center: Vec2(x: x, z: 0.4), width: 0.8, depth: 0.6, yawDegrees: 0),
            height: 2, blocksFloor: true, origin: uid == nil ? .annotated : .detected, sourceUID: uid)
    }

    /// A plan's object of the kind `closet`, with the uid `uid-built`.
    private func closetToBuild() -> FeatureReading {
        var features = FeatureReading.none
        features.proposals = [
            FeatureProposal(
                id: "uid-built", symbol: "closet", words: "Closet", feature: closetFeature("", x: 4, uid: "uid-built"),
                heightFromFile: true, isExact: true, placement: .placed)
        ]
        features.furnitureUIDs = ["uid-built"]
        return features
    }

    @Test func aNewClosetNeverTakesAUsedID() throws {
        var old = try found()
        old.fixedFeatures = [closetFeature("closet-2", x: 2)]
        let plan = plan(
            try old.validated(), from: try found(), reading: offering(), features: closetToBuild(),
            usedIDs: ["closet-1"], choices: RoomUpdateChoices(features: ["uid-built": true]))
        #expect(plan.closets == [.added(closetID: "closet-3", foundIndex: 1)])
        #expect(plan.room.closets?.map(\.id) == ["closet-3"])
        #expect(plan.room.fixedFeatures.map(\.id) == ["closet-2", "closet-4"])
    }

    /// The old room's closet door `closet-1` is gone from the plan, and a layout may still name it.
    @Test func aNewClosetNeverTakesARemovedDoorsID() throws {
        let old = try found { room in
            room.openings.append(
                Opening(
                    id: "closet-1", kind: .closetDoor, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0,
                    height: 2.03, origin: .detected, sourceUID: "uid-old-door"))
        }
        let plan = plan(old, from: try found(), reading: offering())
        #expect(plan.openings.contains(.removed(openingID: "closet-1", kind: .closetDoor)))
        #expect(plan.closets == [.added(closetID: "closet-2", foundIndex: 1)])
    }

    /// A door of the room may be called `closet-1`, whether the plan still has it or not.
    @Test(arguments: [false, true])
    func aFeatureNeverTakesADoorsID(isGone: Bool) throws {
        func withDoor(_ id: String) throws -> Room {
            try found { room in
                room.openings.append(
                    Opening(
                        id: id, kind: .closetDoor, wallID: "wall-1", offset: 1, width: 0.8, sillHeight: 0,
                        height: 2.03, origin: .detected, sourceUID: "uid-old-door"))
            }
        }
        let plan = plan(
            try withDoor("closet-1"), from: isGone ? try found() : try withDoor("door-9"), features: closetToBuild(),
            choices: RoomUpdateChoices(features: ["uid-built": true]))
        #expect((plan.room.opening("closet-1") == nil) == isGone)
        #expect(plan.room.fixedFeatures.map(\.id) == ["closet-2"])
    }

    /// The hall with `door-6` 0.1 m farther along its wall.
    private func withDoorMoved() throws -> Room {
        try found { room in
            for index in room.openings.indices where room.openings[index].id == "door-6" {
                room.openings[index].offset += 0.1
            }
        }
    }

    @Test func aDoorANewClosetTakesIsSaidToBeAClosetDoor() throws {
        let kinds = ["door-6", "door-7"].map {
            RoomUpdatePlan.OpeningChange.kindChanged(openingID: $0, from: .door, to: .closetDoor)
        }
        let added = plan(try found(), from: try found(), reading: offering())
        #expect(added.openings == kinds)
        #expect(
            RoomUpdateText.openings(added) == [
                "door-6, on the right wall: now a closet door, not a door",
                "door-7, on the right wall: now a closet door, not a door",
            ])
        // A door that moved as well keeps that line.
        let moved = plan(try found(), from: try withDoorMoved(), reading: offering())
        #expect(moved.openings.count == 3 && kinds.allSatisfy(moved.openings.contains))
        #expect(moved.openings.contains { if case .moved("door-6", _) = $0 { true } else { false } })
    }

    @Test func aClosetNotAddedChangesNoOpening() throws {
        let offered = plan(
            try found(), from: try found(), reading: offering(), choices: RoomUpdateChoices(closets: [1: false]))
        var low = closet()
        low.ceilingHeight = 1.93
        let refused = plan(try found(), from: try found(), reading: offering(low))
        #expect(why(refused) != nil && offered.openings.isEmpty && refused.openings.isEmpty)
    }

    /// The plan's closet grew over a second door.
    @Test func aDoorAClosetGainsIsSaidToBeAClosetDoor() throws {
        let before = closet(z: 1.5...3, doors: ["door-6"])
        let plan = plan(
            try house(shape: before), from: try found(), reading: reading(closet: closet(), previous: before))
        #expect(plan.room.closets?.first?.openingIDs == ["door-6", "door-7"])
        #expect(plan.openings == [.kindChanged(openingID: "door-7", from: .door, to: .closetDoor)])
        #expect(RoomUpdateText.openings(plan) == ["door-7, on the right wall: now a closet door, not a door"])
        #expect(lines(plan).last == "closet-1: door-7 now leads into it")
        #expect(lines(plan).count == 2 && !lines(plan).contains { $0.contains("unchanged") }, "\(lines(plan))")
    }

    @Test func aNewClosetLowerThanItsDoorIsRefused() throws {
        var low = closet()
        low.ceilingHeight = 1.93
        let plan = plan(try found(), from: try found(), reading: offering(low))
        let why = try #require(why(plan), "\(plan.closets)")
        #expect(why.hasPrefix("its ceiling is 6′ 4″, below the top of opening 'door-6' (6′ 8″)"), "\(why)")
        #expect(plan.room.closets == nil && plan.room.opening("door-6")?.kind == .door)
    }

    @Test func aNewClosetBehindTheMainEntryIsRefused() throws {
        var old = try found()
        old.mainEntryID = "door-6"
        let plan = plan(old, from: try found(), reading: offering())
        #expect(why(plan) == "it is behind door-6, the room's main entry")
        #expect(plan.room.mainEntryID == "door-6" && plan.room.closets == nil && plan.attachments.isEmpty)
    }

    @Test func aNewClosetOverADrawnOneIsRefused() throws {
        let old = try house(origin: .annotated, uid: nil)
        let plan = plan(old, from: try found(), reading: offering(closet(depth: 2.3)))
        #expect(
            plan.closets == [
                .unchanged(closetID: "closet-1"),
                .refused(foundIndex: 1, why: "closet-1, which is yours, is there"),
            ])
        #expect(plan.room.closets == old.closets)
        let line =
            "New closet · \(ClosetText.size(closet(depth: 2.3), in: plan.room)) · door-6, door-7: can't be added: "
        #expect(lines(plan) == ["unchanged: closet-1", line + "closet-1, which is yours, is there"])
    }

    /// Its door looks onto nothing, since the closet is on the other side of the room.
    @Test func aNewClosetThatDoesNotFitItsDoorIsRefused() throws {
        var away = closet()
        away.outline = away.outline.map { $0 + Vec2(x: 3, z: 0) }
        let plan = plan(try found(), from: try found(), reading: offering(away))
        #expect(why(plan) == "it does not fit behind its wall", "\(plan.closets)")
    }

    @Test func anUnrecognizedNeighborIsNotListed() throws {
        let plan = plan(try found(), from: try found(), reading: offering { $0.proposals[0].recognized = false })
        #expect(plan.closets.isEmpty && plan.closetProposals.isEmpty && plan.room.closets == nil)
    }

    @Test func aNewClosetWhoseUIDTwoRoomsHoldIsRefused() throws {
        let plan = plan(try found(), from: try found(), reading: offering { $0.sharedUIDs = [Self.uid] })
        #expect(why(plan) == "another room of the plan has the same ID in MagicPlan")
        #expect(plan.room.closets == nil)
    }

    @Test func takingTheLastWayInIsSaid() throws {
        let hall = try found(without: ["door-1"])
        let taken = plan(hall, from: hall, reading: offering())
        #expect(taken.leavesNoWayIn && taken.issues.isEmpty && taken.closetsCarried.isEmpty)
        #expect(taken.room.closets?.count == 1)
        #expect(lines(taken).last == "The room would have no way in: every door leads into a closet.")
        #expect(
            !plan(hall, from: hall, reading: offering(), choices: RoomUpdateChoices(bringsClosets: false)).leavesNoWayIn
        )
    }

    /// The closet the room had grows over the only other door, or the way in is gone and its doors are all that is
    /// left.
    @Test func aClosetTheRoomHadMayTakeTheLastWayIn() throws {
        let small = closet(z: 1.5...3, doors: ["door-6"])
        let hall = try found(without: ["door-1"])
        let grown = plan(
            try house(shape: small, in: hall), from: hall, reading: reading(closet: closet(), previous: small))
        #expect(grown.room.closets?.first?.openingIDs == ["door-6", "door-7"])
        #expect(grown.leavesNoWayIn && lines(grown).last == ClosetText.noWayInAfterUpdate)
        #expect(canApply(grown))
        let shut = plan(try house(), from: hall, reading: reading(closet: closet(), previous: closet()))
        #expect(shut.leavesNoWayIn)
        // It had none before, or has no door at all left, which the openings say.
        let none = try house(in: hall)
        #expect(!plan(none, from: hall, reading: reading(closet: closet(), previous: closet())).leavesNoWayIn)
        let doorless = try found(without: ["door-1", "door-6", "door-7"])
        #expect(!plan(try found(), from: doorless).leavesNoWayIn)
        #expect(!plan(try house(), from: try found(), reading: reading(closet: closet())).leavesNoWayIn)
    }

    /// The last way in is raised past what a person steps over and leads into no closet, so not every door leads into one.
    @Test func aLastDoorTooHighToStepOverIsNotSaidToLeadIntoACloset() throws {
        let raised = try found { room in
            guard let index = room.openings.firstIndex(where: { $0.id == "door-1" }) else { return }
            room.openings[index].sillHeight = 0.4
            room.openings[index].height = 1.6
        }
        let plan = plan(
            try house(), from: raised, reading: reading(closet: closet(), previous: closet()),
            choices: RoomUpdateChoices(
                keepOld: [.sill(openingID: "door-1"): false, .height(openingID: "door-1"): false]))
        #expect(plan.room.waysIn().isEmpty && plan.room.opening("door-1")?.kind == .door)
        #expect(!plan.leavesNoWayIn && lines(plan) == ["unchanged: closet-1"], "\(lines(plan))")
    }

    // MARK: What is built into a closet (decision 1813)

    /// Shelves 1 m long along the back wall of `closet()`, 2 m from the front.
    private static let shelves = FixedFeature(
        id: "shelving-1", kind: .shelving,
        footprint: OrientedBox(center: Vec2(x: 7.9, z: 2.3), width: 1, depth: 0.4, yawDegrees: 270), height: 2,
        blocksFloor: true, origin: .annotated)

    private func shelved(_ room: Room) throws -> Room {
        try room.answering(.setFixedFeatures([Self.shelves], closetID: "closet-1"))
    }

    @Test func builtInsStayInAClosetThePlanChanges() throws {
        let old = try shelved(try house())
        let plan = plan(old, from: try found(), reading: reading(closet: closet(depth: 2.3), previous: closet()))
        #expect(same(plan.room.closets?.first?.outline, closet(depth: 2.3).outline))
        #expect(plan.room.closets?.first?.fixedFeatures == [Self.shelves])
        // An update that changes nothing of the closet leaves the room's file as it was.
        let same = self.plan(old, from: try found(), reading: reading(closet: closet(), previous: closet()))
        #expect(same.closets == [.unchanged(closetID: "closet-1")] && same.room.closets == old.closets)
    }

    @Test func aPlanShapeThatDoesNotHoldThemIsNotTaken() throws {
        let old = try shelved(try house())
        let plan = plan(old, from: try found(), reading: reading(closet: closet(depth: 1.5), previous: closet()))
        let why = "MagicPlan's shape puts 'shelving-1' outside the closet's outline"
        #expect(plan.closets == [.kept(closetID: "closet-1", why: why)])
        #expect(plan.room.closets == old.closets && canApply(plan))
    }

    @Test func aPlanCeilingBelowThemIsNotTaken() throws {
        var tall = Self.shelves
        tall.height = 2.4
        let old = try house().answering(.setFixedFeatures([tall], closetID: "closet-1"))
        var lower = closet()
        lower.ceilingHeight = 2.2
        let plan = plan(old, from: try found(), reading: reading(closet: lower, previous: closet()))
        #expect(plan.room.closets == old.closets && canApply(plan))
        #expect(lines(plan).contains { $0.contains("'shelving-1'") }, "\(lines(plan))")
    }

    /// An empty closet gone from the plan goes with it, but not one somebody built shelves into.
    @Test func aGoneClosetWithBuiltInsStays() throws {
        let old = try shelved(try house())
        let plan = plan(old, from: try found(), reading: goneReading())
        #expect(plan.room.closets == old.closets && plan.goneClosets == ["closet-1": false])
        #expect(lines(plan).contains { $0.contains("shelving-1 is built into it") }, "\(lines(plan))")
        let removed = self.plan(
            old, from: try found(), reading: goneReading(),
            choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(removed.closets == [.removed(closetID: "closet-1")] && removed.room.closets == nil)
        #expect(lines(removed).contains { $0.contains("shelving-1 is built into it") }, "\(lines(removed))")
    }

    @Test func aClosetWithBuiltInsAndNoPlaceBlocks() throws {
        let old = try shelved(try house())
        let plan = plan(old, from: try found(without: ["door-6", "door-7"]), reading: goneReading())
        guard case .blocked("closet-1", _) = plan.closets.first else {
            Issue.record("not blocked: \(plan.closets)")
            return
        }
        #expect(!canApply(plan))
    }

    @Test func builtInsMoveAndTurnWithTheirClosetsDoor() throws {
        let old = try shelved(try drawn())
        let lean = 1.5 * tan(3 * Double.pi / 180)
        let new = try found(without: ["door-7"]) { room in
            outline(&room, [Vec2(x: 0, z: 3), Vec2(x: 6 - lean, z: 3), Vec2(x: 6 + lean, z: 0), Vec2(x: 0, z: 0)])
        }
        let plan = plan(old, from: new)
        guard case .movedWithDoor = plan.closets.first else {
            Issue.record("not moved: \(plan.closets)")
            return
        }
        func corners(_ room: Room) throws -> [[Double]] {
            let closet = try #require(room.closets?.first)
            let shelves = try #require(closet.fixedFeatures?.first).footprint
            return shelves.corners.map { corner in closet.outline.map { $0.distance(to: corner) }.sorted() }
        }
        for (before, after) in zip(try corners(old), try corners(plan.room)) {
            #expect(zip(before, after).allSatisfy { abs($0 - $1) < 0.001 }, "\(before) \(after)")
        }
        let turned = try #require(plan.room.closets?.first?.fixedFeatures?.first).footprint.yawDegrees
        #expect(abs(abs(turned - 270) - 3) < 0.01, "\(turned)")
    }

    // MARK: Closets gone from the plan

    /// A plan that no longer has the closet, whose shape at the previous import was `previous`.
    private func goneReading(previous: Closet? = nil) -> ClosetReading {
        reading(previous: previous ?? closet(), uids: [])
    }

    private static let dressed: ClosetContents = ["closet-1": ["main": ["dresser-1"]]]

    @Test func anEmptyClosetGoneFromThePlanIsRemoved() throws {
        let plan = plan(try house(), from: try found(), reading: goneReading())
        #expect(plan.closets == [.removed(closetID: "closet-1")])
        #expect(plan.room.closets == nil && plan.dropped.isEmpty && plan.attachments.isEmpty)
        #expect(plan.room.opening("door-6")?.kind == .closetDoor && plan.room.opening("door-7")?.kind == .closetDoor)
        #expect(plan.goneClosets == ["closet-1": true])
        #expect(lines(plan) == ["closet-1 is gone from the plan: will be removed; its doors stay"])
    }

    /// Its doors are gone as well, which would otherwise drop it for that.
    @Test func anEmptyClosetGoneWithItsDoorsIsRemoved() throws {
        let plan = plan(try house(), from: try found(without: ["door-6", "door-7"]), reading: goneReading())
        #expect(plan.closets == [.removed(closetID: "closet-1")] && plan.dropped.isEmpty)
        #expect(lines(plan) == ["closet-1 is gone from the plan: will be removed"])
    }

    /// With no choice made it is MagicPlan's still, so it is dropped and named, with the furniture that stood in it.
    @Test func aFurnishedGoneClosetWithNoPlaceIsDropped() throws {
        let plan = plan(
            try house(), from: try found(without: ["door-6", "door-7"]), reading: goneReading(), contents: Self.dressed)
        let why = "door-6 and door-7 are no longer in the room"
        #expect(plan.closets == [.dropped(closetID: "closet-1", why: why)] && canApply(plan))
        #expect(plan.room.closets == nil)
        #expect(
            lines(plan, contents: Self.dressed) == [
                "closet-1 is gone from the plan and will be removed: \(why); 1 item stands in it"
            ])
    }

    /// The owner unchecked its removal, so it is theirs, and with no place it stops the update until its removal is
    /// checked: its doors are gone, or its wall moved into it.
    @Test(arguments: [false, true])
    func aGoneClosetTheOwnerKeepsWithNoPlaceBlocks(wallMoved: Bool) throws {
        let new = try wallMoved ? found(east: 6.5) : found(without: ["door-6", "door-7"])
        func plan(removing: Bool) throws -> RoomUpdatePlan {
            self.plan(
                try house(), from: new, reading: goneReading(),
                choices: RoomUpdateChoices(closetRemovals: ["closet-1": removing]))
        }
        let kept = try plan(removing: false)
        let why = wallMoved ? "it no longer fits behind its wall" : "door-6 and door-7 are no longer in the room"
        #expect(kept.closets == [.blocked(closetID: "closet-1", why: why)])
        #expect(!canApply(kept) && kept.room.closets == nil)
        let fault = wallMoved ? "no longer fits behind its wall" : "has no place in the updated room: \(why)"
        #expect(lines(kept) == ["closet-1 is gone from the plan and \(fault). Remove it to update the room."])
        let removed = try plan(removing: true)
        #expect(removed.closets == [.removed(closetID: "closet-1")] && canApply(removed))
    }

    @Test func aClosetWithFurnitureGoneFromThePlanStays() throws {
        let old = try house()
        let kept = plan(old, from: try found(), reading: goneReading(), contents: Self.dressed)
        #expect(kept.closets == [.leftThoughGone(closetID: "closet-1", canRemove: true)])
        #expect(kept.room.closets == old.closets && kept.room.closets?.first?.sourceUID == Self.uid)
        #expect(kept.goneClosets == ["closet-1": false])
        let line = "closet-1 is gone from the plan: kept; dresser-1 stands in it in main"
        #expect(lines(kept, contents: Self.dressed) == [line])
        let removed = plan(
            old, from: try found(), reading: goneReading(), contents: Self.dressed,
            choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(removed.closets == [.removed(closetID: "closet-1")] && removed.room.closets == nil)
    }

    @Test func anEditedClosetGoneFromThePlanStays() throws {
        let old = try house(origin: .annotated, shape: closet(depth: 1.5))
        let plan = plan(old, from: try found(), reading: goneReading())
        #expect(plan.closets == [.leftThoughGone(closetID: "closet-1", canRemove: true)])
        #expect(plan.room.closets == old.closets)
        #expect(lines(plan) == ["closet-1 is gone from the plan: kept; its shape may be yours"])
    }

    /// It is the owner's drawing from then on, so a later plan neither asks about it nor replaces it.
    @Test func keepingAGoneClosetMakesItTheOwners() throws {
        let old = try house()
        let kept = plan(
            old, from: try found(), reading: goneReading(),
            choices: RoomUpdateChoices(closetRemovals: ["closet-1": false]))
        #expect(kept.closets == [.leftThoughGone(closetID: "closet-1", canRemove: true)])
        let closet = try #require(kept.room.closets?.first)
        #expect(closet.sourceUID == nil && closet.origin == .annotated && closet.outline == old.closets?.first?.outline)
        let later = plan(kept.room, from: try found(), reading: goneReading())
        #expect(later.closets == [.unchanged(closetID: "closet-1")] && later.room.closets == kept.room.closets)
        #expect(lines(kept) == ["closet-1 is gone from the plan: kept, and yours from now on"])
        #expect(lines(later) == ["unchanged: closet-1"] && later.goneClosets.isEmpty)
    }

    /// What a removal box shows with no choice made, which a choice that says the same is dropped for. A closet with
    /// furniture in it and no place is dropped then, and so has no box: either choice made earlier stays one.
    @Test func aRemovalBoxKnowsWhatItShowsWithNoChoice() throws {
        func shown(
            _ choice: Bool?, without gone: Set<String> = [], contents: ClosetContents = [:], isDrawn: Bool = false
        ) throws -> [String: Bool] {
            plan(
                try isDrawn ? house(origin: .annotated, uid: nil) : house(), from: try found(without: gone),
                reading: goneReading(), contents: contents,
                choices: RoomUpdateChoices(closetRemovals: choice.map { ["closet-1": $0] } ?? [:])
            ).closetRemovalDefaults
        }
        let doors: Set<String> = ["door-6", "door-7"]
        for choice in [nil, true, false] {
            #expect(try shown(choice) == ["closet-1": true])
            #expect(try shown(choice, without: doors) == ["closet-1": true])
            #expect(try shown(choice, contents: Self.dressed) == ["closet-1": false])
            #expect(try shown(choice, without: doors, isDrawn: true) == ["closet-1": false])
            #expect(try shown(choice, without: doors, contents: Self.dressed).isEmpty)
        }
    }

    /// Keeping its shape asks nothing of a closet the plan does not have, so the update is made once.
    @Test func onlyClosetsThePlanHasAreTriedInItsShape() throws {
        func runs(_ old: Room, _ reading: ClosetReading) throws -> Int {
            let correspondence = RoomCorrespondence.make(old: old, new: try found())
            var count = 0
            _ = ClosetUpdate.make(choices: RoomUpdateChoices(keepOldShape: ["closet-1": true])) { choices, asking in
                count += 1
                return ClosetUpdate.make(
                    old: old, room: correspondence.aligned, correspondence: correspondence, reading: reading,
                    contents: [:], unread: [], usedIDs: [], choices: choices, asking: asking,
                    settleCeiling: { _, old, _, _ in (old, false) })
            }
            return count
        }
        #expect(try runs(house(origin: .annotated, uid: nil), goneReading()) == 1)
        #expect(try runs(house(), goneReading()) == 1)
        #expect(try runs(house(), reading(closet: closet(), previous: closet())) > 1)
    }

    @Test func anUnreadLayoutKeepsAGoneCloset() throws {
        let old = try house()
        for choice in [nil, true, false] {
            let plan = plan(
                old, from: try found(), reading: goneReading(), unread: ["broken"],
                choices: RoomUpdateChoices(closetRemovals: choice.map { ["closet-1": $0] } ?? [:]))
            #expect(plan.closets == [.leftThoughGone(closetID: "closet-1", canRemove: false)])
            #expect(plan.room.closets == old.closets)
            let line = "closet-1 is gone from the plan: kept; the layout broken cannot be read"
            #expect(lines(plan, unread: ["broken"]) == [line])
        }
    }

    @Test func aPlanWithoutUIDsRemovesNothing() throws {
        var reading = goneReading()
        reading.tellsGone = false
        let old = try house()
        let plan = plan(old, from: try found(), reading: reading)
        #expect(plan.closets == [.unchanged(closetID: "closet-1")] && plan.room.closets == old.closets)
    }

    @Test func aClosetStillInThePlanButNotReachedStays() throws {
        let old = try house()
        for choice in [nil, true, false] {
            let plan = plan(
                old, from: try found(), reading: reading(previous: closet()),
                choices: RoomUpdateChoices(closetRemovals: choice.map { ["closet-1": $0] } ?? [:]))
            #expect(
                plan.closets == [
                    .kept(
                        closetID: "closet-1",
                        why: "the plan still has it, but not as a closet behind a door of this room")
                ])
            #expect(plan.room.closets == old.closets && plan.attachments.isEmpty)
            #expect(
                lines(plan) == [
                    "closet-1: kept as it was: the plan still has it, but not as a closet behind a door of this room"
                ])
        }
    }

    /// The door it lost and why it stays are both said.
    @Test func aClosetNotReachedThatLostADoorSaysBoth() throws {
        let plan = plan(try house(), from: try found(without: ["door-6"]), reading: reading(previous: closet()))
        let why = "the plan still has it, but not as a closet behind a door of this room"
        #expect(plan.closets == [.kept(closetID: "closet-1", why: why)])
        #expect(plan.room.closets?.first?.openingIDs == ["door-7"] && plan.attachments.isEmpty)
        #expect(
            lines(plan) == [
                "closet-1: door-6 is gone; it keeps door-7", "closet-1: otherwise kept as it was: \(why)",
            ])
    }

    /// The plan has one closet the room does not and lacks the one it has.
    @Test func leavingClosetsAddsAndRemovesNone() throws {
        let old = try house(shape: closet(z: 1.5...3, doors: ["door-6"]))
        let reading = reading(
            closet: closet(z: 0...1.45, doors: ["door-7"]), previous: closet(z: 1.5...3, doors: ["door-6"]),
            uid: "uid-new")
        let left = plan(old, from: try found(), reading: reading, choices: RoomUpdateChoices(bringsClosets: false))
        #expect(
            left.closets == [
                .leftThoughGone(closetID: "closet-1", canRemove: true), .offered(foundIndex: 1, reason: nil),
            ])
        #expect(left.room.closets == old.closets && left.attachments.isEmpty)
        #expect(lines(left).first == "closet-1 is gone from the plan: kept")
        #expect(RoomUpdateText.leftClosets(left) == "add a new closet behind door-7 and remove closet-1")
        // A choice the owner made still counts.
        let chosen = plan(
            old, from: try found(), reading: reading,
            choices: RoomUpdateChoices(closetRemovals: ["closet-1": true], closets: [1: true], bringsClosets: false))
        #expect(chosen.closets == [.removed(closetID: "closet-1"), .added(closetID: "closet-2", foundIndex: 1)])
        let brought = plan(old, from: try found(), reading: reading)
        #expect(brought.closets == chosen.closets && brought.room.closets == chosen.room.closets)
        #expect(RoomUpdateText.leftClosets(brought) == nil)
    }

    /// A closet kept for its furniture is not lost to one the plan made larger, whichever comes first in the room.
    @Test(arguments: [false, true])
    func aGoneClosetThatStaysKeepsItsPlace(goneFirst: Bool) throws {
        let small = closet(z: 0...1.45, doors: ["door-7"])
        var old = try house(uid: "uid-grown", shape: small)
        old = try house(shape: closet(z: 1.5...3, doors: ["door-6"]), in: old)
        if goneFirst { old.closets?.reverse() }
        var reading = reading(closet: closet(z: 0...2, doors: ["door-7"]), uid: "uid-grown")
        reading.previous = ["uid-grown": small, Self.uid: closet(z: 1.5...3, doors: ["door-6"])]
        let contents: ClosetContents = ["closet-2": ["main": ["dresser-1"]]]
        let kept = plan(old, from: try found(), reading: reading, contents: contents)
        #expect(kept.closets.contains(.leftThoughGone(closetID: "closet-2", canRemove: true)), "\(kept.closets)")
        #expect(kept.room.closets == old.closets)
        // With it removed the other has the room.
        let removed = plan(old, from: try found(), reading: reading)
        #expect(removed.closets.contains(.removed(closetID: "closet-2")))
        #expect(removed.room.closets?.map(\.id) == ["closet-1"])
        #expect(same(removed.room.closets?.first?.outline, closet(z: 0...2).outline))
    }
}
