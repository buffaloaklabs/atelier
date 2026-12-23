import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// What a room update does with the closets a room has, through `RoomUpdatePlan.make` (decisions 1457 to 1459). The room
/// is the made-up hall of `ClosetSamples`, its closet behind the east wall.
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
        unconfirmed: [UnconfirmedValue] = [], contents: ClosetContents = [:], choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        let plan = RoomUpdatePlan.make(
            old: old, oldUnconfirmed: unconfirmed, previous: previous, found: foundRoom(new), reading: .none,
            match: RoomUpdateMatch(foundIndex: 0, slug: old.id, how: .sourceUID), closets: reading,
            closetContents: contents, choices: choices)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        return plan
    }

    private func foundRoom(_ room: Room) -> FoundRoom {
        FoundRoom(
            name: room.name, floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: [], room: room,
            log: ExtractionLog(), status: .pending)
    }

    private func canApply(_ plan: RoomUpdatePlan) -> Bool {
        RoomUpdateReview(
            recordID: "made-up", importedAt: Date(timeIntervalSince1970: 1_790_000_000), found: foundRoom(plan.before),
            plan: plan, layouts: [],
            furniture: FurnitureImportPlan(
                furniture: MagicPlanFurniture(items: [], problems: [], reasons: []), catalog: []),
            activeVariant: "main"
        ).canApply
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
        #expect(RoomUpdateText.answers(plan).contains("closet-1 was kept as it was: \(why.first ?? "")."))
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
                    why: "moved with door-6, its outline reaches into closet 'closet-2'"),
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
                    closetID: "closet-2", why: "moved with door-7, its outline reaches into closet 'closet-3'"),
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
            RoomUpdateText.openings(blocked).contains("\(door.id) removed (its wall, wall-2, is gone)"),
            "\(RoomUpdateText.openings(blocked))")
        let removed = plan(
            old, from: new, previous: previous, choices: RoomUpdateChoices(closetRemovals: ["closet-1": true]))
        #expect(removed.closets == [.removed(closetID: "closet-1")])
        #expect(canApply(removed) && removed.room.closets == nil)
        #expect(RoomUpdateText.answers(removed).contains("closet-1 will be removed."))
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
        #expect(RoomUpdateText.openings(plan).contains("passage-1 removed (window-1 is there now)"))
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
}
