import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Planning an updated room and carrying the owner's answers (decisions 1043 to 1045).
struct RoomUpdatePlanTests {
    private static let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    /// The house room imported from the before plan, and the found room and features of the after plan.
    private struct Setup {
        var old: Room
        var found: FoundRoom
        var reading: FeatureReading
    }

    private func setUp(reversed: Bool = false) throws -> Setup {
        let pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
        let (oldXML, newXML) =
            reversed
            ? (Data(pair.after.planXML().utf8), Data(pair.before.planXML().utf8))
            : (Data(pair.before.planXML().utf8), Data(pair.after.planXML().utf8))
        var old = try Self.importer.importPlan(planXML: oldXML).rooms[0].extracted.room.validated()
        old.id = "made-up-living"
        old.roomType = .livingRoom
        old.about = "A made-up reading room."
        let result = try Self.importer.importPlan(planXML: newXML).rooms[0]
        let found = FoundRoom(
            name: result.extracted.room.name, floor: result.floor, proposals: result.proposals,
            ceilingSource: result.ceilingSource, unconfirmed: result.unconfirmed, issues: result.issues,
            room: result.extracted.room, log: result.extracted.log, status: .pending)
        let reading = FeatureReading.read(
            planXML: newXML, floor: "Made-up Floor", room: "Made-up Living", found: found.room)
        return Setup(old: old, found: found, reading: reading)
    }

    private func plan(
        _ setup: Setup, unconfirmed: [UnconfirmedValue] = [], previous: PreviousImport? = nil,
        usedIDs: Set<String> = [], choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        RoomUpdatePlan.make(
            old: setup.old, oldUnconfirmed: unconfirmed, previous: previous, found: setup.found,
            reading: setup.reading, match: RoomUpdateMatch(foundIndex: 0, slug: setup.old.id, how: .sourceUID),
            usedIDs: usedIDs, choices: choices)
    }

    /// Every feature MagicPlan names exactly brought in, as `--accept-features` does.
    private func accepting(_ setup: Setup) -> RoomUpdateChoices {
        RoomUpdateChoices(
            features: Dictionary(uniqueKeysWithValues: setup.reading.proposals.map { ($0.id, $0.isRecommended) }))
    }

    private func door(_ room: Room) throws -> Opening { try #require(room.openings.first { $0.id == "door-1" }) }
    private func westWindow(_ room: Room) throws -> Opening {
        try #require(room.openings.first { $0.kind == .window && abs($0.segment(in: room)!.a.x) < 0.05 })
    }
    private func eastWindow(_ room: Room) throws -> Opening {
        try #require(room.openings.first { $0.kind == .window && $0.segment(in: room)!.a.x > 4 })
    }
    private func wall(_ room: Room, z: Double) throws -> Wall {
        try #require(room.walls.first { abs($0.start.z - z) < 1e-6 && abs($0.end.z - z) < 1e-6 })
    }

    @Test func theRoomKeepsItsIdentityAndFrameAndValidates() throws {
        let setup = try setUp()
        let plan = plan(setup)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.room.id == "made-up-living" && plan.room.name == setup.old.name)
        #expect(plan.room.about == "A made-up reading room." && plan.room.schemaVersion == Room.aboutSchemaVersion)
        #expect(plan.room.roomType == .livingRoom && plan.carried.contains("the room's type"))
        #expect(plan.room.provenance.worldFromRoom == setup.old.provenance.worldFromRoom)
        #expect(plan.room.sourceUID == SyntheticMagicPlanUpdate.roomUID)
        // With no earlier import the owner's ceiling stands, so MagicPlan's, 5 cm higher, is only offered (decision 1578).
        #expect(plan.ceiling == nil)
        let ceiling = try #require(plan.conflicts.first { $0.value == .ceiling })
        #expect(ceiling.keepsOld && abs(ceiling.new - ceiling.old - 0.05) < 1e-9)
        #expect(plan.walls.contains { if case .split = $0 { true } else { false } })
        #expect(plan.walls.contains { if case .moved(_, let by) = $0 { abs(by - 0.04) < 1e-6 } else { false } })
        #expect(plan.openings.contains(.added(openingID: "door-2", kind: .door, needsSwing: true)))
        #expect(plan.openingAgreement == OpeningAgreement(agree: 2, removed: 1, disagree: 0))
    }

    @Test func aDoorsSwingKindAndGlassCarry() throws {
        var setup = try setUp()
        let index = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        setup.old.openings[index].kind = .closetDoor
        setup.old.openings[index].swing = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)
        setup.old.openings[index].glazed = true
        let plan = plan(setup)
        let door = try door(plan.room)
        #expect(door.kind == .closetDoor && door.glazed == true)
        #expect(door.swing == DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward))
        #expect(plan.carried.contains("door-1's swing") && plan.carried.contains("door-1's glass"))
        #expect(plan.magicPlanProposals.swings["door-1"] == nil)
        #expect(plan.magicPlanProposals.swings["door-2"] != nil)
    }

    @Test func aPassageTheOwnerMadeStaysOne() throws {
        var setup = try setUp()
        let index = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        setup.old.openings[index].kind = .passage
        setup.old.openings[index].swing = nil
        let plan = plan(setup)
        #expect(try door(plan.room).kind == .passage)
        #expect(plan.carried.contains("door-1 as a passage, though MagicPlan calls it a door"))
    }

    @Test func theMainEntryIsCarriedOrDroppedAndNamed() throws {
        var setup = try setUp()
        setup.old.mainEntryID = "door-1"
        #expect(plan(setup).room.mainEntryID == "door-1")
        setup.found.room.openings.removeAll { $0.kind == .door && $0.sourceUID != "a17e00ff.000000ff" }
        let plan = plan(setup)
        #expect(plan.room.mainEntryID == nil)
        #expect(plan.dropped.contains(DroppedAnswer(what: "the main entry, door-1", why: "the door is gone")))
    }

    @Test func coveringsFollowTheirWindows() throws {
        var setup = try setUp()
        let shade = WindowCovering(type: .roller, source: .lab)
        let kept = try westWindow(setup.old).id
        let gone = try eastWindow(setup.old).id
        setup.old.coverings = [kept, gone].sorted().map { OpeningCovering(openingID: $0, covering: shade) }
        let plan = plan(setup)
        #expect(plan.room.coverings?.map(\.openingID) == [kept])
        #expect(plan.carried.contains("\(kept)'s covering"))
        #expect(plan.dropped.contains(DroppedAnswer(what: "\(gone)'s covering", why: "the window is gone")))
    }

    @Test func aWallFinishStaysOnAMovedWallAndIsDroppedOnASplitOne() throws {
        var setup = try setUp()
        let paint = SurfaceFinish(kind: .paint, source: .lab)
        let west = try #require(setup.old.walls.first { abs($0.start.x) < 1e-6 && abs($0.end.x) < 1e-6 })
        let south = try wall(setup.old, z: 4.88)
        setup.old.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .lab), walls: paint,
            wallFinishes: [WallFinish(wallID: west.id, finish: paint), WallFinish(wallID: south.id, finish: paint)]
                .sorted { a, b in
                    setup.old.walls.firstIndex { $0.id == a.wallID }! < setup.old.walls.firstIndex {
                        $0.id == b.wallID
                    }!
                })
        let plan = plan(setup)
        #expect(plan.room.surfaces?.wallFinishes.map(\.wallID) == [west.id])
        #expect(plan.room.surfaces?.floor != nil && plan.room.surfaces?.walls != nil)
        #expect(Set(plan.finishesCarried) == ["floor", "walls", west.id])
        #expect(plan.finishesDropped == [DroppedAnswer(what: "\(south.id)'s finish", why: "the wall split")])
        #expect(plan.issues.isEmpty)
    }

    @Test func aWallFinishOnAMergedWallIsDropped() throws {
        var setup = try setUp(reversed: true)
        let piece = try wall(setup.old, z: 4.88)
        // The walls alone: the floor is settled apart (`FloorUpdateTests`).
        setup.found.room.surfaces = nil
        setup.old.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: piece.id, finish: .init(kind: .paint, source: .lab))
        ])
        let plan = plan(setup)
        #expect(plan.room.surfaces == nil)
        #expect(
            plan.finishesDropped == [DroppedAnswer(what: "\(piece.id)'s finish", why: "the wall merged with another")])
        #expect(plan.walls.contains { if case .merged = $0 { true } else { false } })
    }

    /// The room holds a partition 0.11 m thick, and the plan has not changed (decision 1575).
    @Test func aFinishOnOneFaceOfAThinPartitionIsCarried() throws {
        var old = try PartitionSample.room()
        let face = try PartitionSample.faces(of: old).west
        let paint = WallFinish(wallID: face, finish: SurfaceFinish(kind: .paint, source: .lab))
        old.surfaces = RoomSurfaces(wallFinishes: [paint])
        let plan = closetPlan(old, from: try PartitionSample.room())
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.finishesCarried == [face] && plan.finishesDropped.isEmpty)
        #expect(plan.room.surfaces?.wallFinishes == [paint])
        #expect(plan.walls.isEmpty, "\(plan.walls)")
    }

    // MARK: The owner's values (decision 1052)

    /// The setup with the owner's west-window sill measured at 0.9 m, and what MagicPlan said at the earlier import: the
    /// before room, its sill `was`.
    private func measuredSill(was: Double?) throws -> (Setup, PreviousImport?, String) {
        var setup = try setUp()
        let window = try westWindow(setup.old)
        let index = try #require(setup.old.openings.firstIndex { $0.id == window.id })
        var previous = setup.old
        setup.old.openings[index].sillHeight = 0.9
        guard let was else { return (setup, nil, window.id) }
        previous.openings[index].sillHeight = was
        return (setup, PreviousImport(room: previous, sharesIDs: true), window.id)
    }

    @Test func anOwnersValueMagicPlanDidNotChangeStandsWithNoConflict() throws {
        let newSill = try westWindow(try setUp().found.room).sillHeight
        let (setup, previous, id) = try measuredSill(was: newSill)
        let plan = plan(setup, previous: previous)
        #expect(!plan.conflicts.contains { $0.value == .sill(openingID: id) })
        #expect(abs(try #require(plan.room.opening(id)).sillHeight - 0.9) < 1e-9)
        #expect(!plan.unconfirmed.contains(.sill(openingID: id)))
    }

    @Test func aValueMagicPlanChangedIsAConflictWithMagicPlansChecked() throws {
        let (setup, previous, id) = try measuredSill(was: 0.75)
        let byDefault = plan(setup, previous: previous)
        let conflict = try #require(byDefault.conflicts.first { $0.value == .sill(openingID: id) })
        #expect(abs(conflict.old - 0.9) < 1e-9 && !conflict.keepsOld && !conflict.keepsOldByDefault)
        #expect(abs(try #require(byDefault.room.opening(id)).sillHeight - conflict.new) < 1e-9)
        let keeping = plan(setup, previous: previous, choices: RoomUpdateChoices(keepOld: [.sill(openingID: id): true]))
        #expect(abs(try #require(keeping.room.opening(id)).sillHeight - 0.9) < 1e-9)
        #expect(!keeping.unconfirmed.contains(.sill(openingID: id)))
    }

    @Test func withNoEarlierNumberTheConflictKeepsTheOwnersValue() throws {
        let (setup, _, id) = try measuredSill(was: nil)
        let byDefault = plan(setup)
        let conflict = try #require(byDefault.conflicts.first { $0.value == .sill(openingID: id) })
        #expect(conflict.keepsOld && conflict.keepsOldByDefault)
        #expect(abs(try #require(byDefault.room.opening(id)).sillHeight - 0.9) < 1e-9)
        let taking = plan(setup, choices: RoomUpdateChoices(keepOld: [.sill(openingID: id): false]))
        #expect(abs(try #require(taking.room.opening(id)).sillHeight - conflict.new) < 1e-9)
    }

    @Test func aCeilingTheOwnerTypedOverMagicPlansDefaultSurvives() throws {
        var setup = try setUp()
        // MagicPlan's ceiling as imported and as now: unchanged; the owner typed 2.6 m at Add.
        let previous = PreviousImport(room: setup.found.room, sharesIDs: false)
        setup.old.ceilingHeight = 2.6
        for index in setup.old.walls.indices { setup.old.walls[index].height = 2.6 }
        let plan = plan(setup, previous: previous)
        #expect(plan.conflicts.isEmpty)
        #expect(abs(plan.room.ceilingHeight - 2.6) < 1e-9)
        // The room's ceiling does not change, so the review announces nothing (decision 1578).
        #expect(plan.ceiling == nil)
        #expect(RoomUpdateText.sections(madeUpReview(of: plan)).first { $0.label == "Ceiling" }?.parts == ["unchanged"])
    }

    /// The Ceiling section says what the room will have, whichever value the owner chooses (decision 1578).
    @Test func theCeilingSectionFollowsTheChoice() throws {
        let setup = try setUp()
        let keeping = plan(setup, choices: RoomUpdateChoices(keepOld: [.ceiling: true]))
        #expect(keeping.conflicts.contains { $0.value == .ceiling } && keeping.ceiling == nil)
        let taking = plan(setup, choices: RoomUpdateChoices(keepOld: [.ceiling: false]))
        #expect(taking.ceiling?.new == taking.room.ceilingHeight && taking.ceiling?.old == setup.old.ceilingHeight)
    }

    // MARK: A full-height opening under the owner's ceiling (decision 1577)

    /// A room whose ceiling the owner lowered to 2.39 m, MagicPlan's 2.44 m at both imports, and a newer plan with one
    /// more opening of `kind`, `height` tall from `sill`, on a free stretch of its first wall.
    private func addedOpening(
        _ kind: Opening.Kind, sill: Double = 0, height: Double, peak: Double? = nil
    ) throws -> RoomUpdatePlan {
        var old = try PartitionSample.room()
        old.ceilingHeight = 2.39
        for index in old.walls.indices { old.walls[index].height = 2.39 }
        old.ceilingPeakHeight = peak
        var new = try PartitionSample.room()
        new.ceilingHeight = 2.44
        for index in new.walls.indices { new.walls[index].height = 2.44 }
        let previous = new
        let wall = try #require(new.walls.first { $0.length > 3.9 && $0.length < 4.1 })
        new.openings = [
            Opening(
                id: "\(kind.rawValue)-1", kind: kind, wallID: wall.id, offset: 1, width: 1.2, sillHeight: sill,
                height: height)
        ]
        return closetPlan(old, from: try new.validated(), previous: previous)
    }

    @Test func aNewFullHeightOpeningStopsAtTheOwnersCeiling() throws {
        let plan = try addedOpening(.passage, height: 2.44)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.conflicts.isEmpty && plan.room.ceilingHeight == 2.39)
        #expect(abs(try #require(plan.room.opening("passage-1")).height - 2.39) < 1e-9)
        let name = RoomUpdateText.named(opening: "passage-1", in: plan.room)
        #expect(
            RoomUpdateText.openings(plan) == [
                "\(name): added", "\(name): 7′ 10″ tall, since MagicPlan's 8′ 0″ is cut to fit under the ceiling",
            ])
    }

    @Test func aNewWindowUpToTheCeilingKeepsItsSill() throws {
        let plan = try addedOpening(.window, sill: 0.9, height: 1.54)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let window = try #require(plan.room.opening("window-1"))
        #expect(abs(window.sillHeight - 0.9) < 1e-9 && abs(window.height - 1.49) < 1e-9)
    }

    /// A window may rise to a vaulted room's highest point; a passage stops at the walls.
    @Test func onlyWhatTheRoomCannotHoldIsCut() throws {
        let window = try addedOpening(.window, sill: 0.9, height: 1.54, peak: 3)
        #expect(window.issues.isEmpty && window.room.opening("window-1")?.height == 1.54)
        #expect(window.room.ceilingPeakHeight == 3)
        let passage = try addedOpening(.passage, height: 2.44, peak: 3)
        #expect(passage.issues.isEmpty, "\(passage.issues)")
        #expect(abs(try #require(passage.room.opening("passage-1")).height - 2.39) < 1e-9)
        // One the owner's ceiling holds is as MagicPlan has it.
        let low = try addedOpening(.passage, height: 2.1)
        #expect(low.room.opening("passage-1")?.height == 2.1)
        #expect(
            RoomUpdateText.openings(low) == ["\(RoomUpdateText.named(opening: "passage-1", in: low.room)): added"])
    }

    /// The same two ceilings, and an opening of the room, `was`, that the newer plan draws up to its ceiling as `now`,
    /// under one uid. MagicPlan had it at the last import as `imported`, `was` when `nil`.
    private func redrawn(
        _ was: Opening, as now: Opening, imported: Opening? = nil, unconfirmed: [UnconfirmedValue] = [],
        choices: RoomUpdateChoices = .defaults
    ) throws -> RoomUpdatePlan {
        func room(ceiling: Double, _ opening: Opening) throws -> Room {
            var room = try PartitionSample.room()
            room.ceilingHeight = ceiling
            for index in room.walls.indices { room.walls[index].height = ceiling }
            var placed = opening
            placed.wallID = try #require(room.walls.first { $0.length > 3.9 && $0.length < 4.1 }).id
            placed.sourceUID = "a17e0a01.00000a01"
            room.openings = [placed]
            return try room.validated()
        }
        return closetPlan(
            try room(ceiling: 2.39, was), from: try room(ceiling: 2.44, now),
            previous: try room(ceiling: 2.44, imported ?? was), unconfirmed: unconfirmed, choices: choices)
    }

    private func opening(_ kind: Opening.Kind, _ id: String, sill: Double = 0, height: Double) -> Opening {
        Opening(id: id, kind: kind, wallID: "", offset: 1, width: 0.9, sillHeight: sill, height: height)
    }

    @Test func anUnmeasuredDoorMadeAFullHeightPassageStopsAtTheOwnersCeiling() throws {
        let plan = try redrawn(
            opening(.door, "door-1", height: 2.03), as: opening(.passage, "passage-1", height: 2.44),
            unconfirmed: [.height(openingID: "door-1")])
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.conflicts.isEmpty)
        let passage = try #require(plan.room.opening("door-1"))
        #expect(passage.kind == .passage && abs(passage.height - 2.39) < 1e-9)
        #expect(
            RoomUpdateText.openings(plan).contains(
                "\(RoomUpdateText.named(opening: "door-1", in: plan.room)): 7′ 10″ tall, since MagicPlan's 8′ 0″ is cut to fit under the ceiling"
            ))
    }

    /// The owner's own height stands uncut when they keep it; MagicPlan's is cut when that is the one taken.
    @Test func aMeasuredHeightIsNeverCut() throws {
        let was = opening(.door, "door-1", height: 2.1)
        let now = opening(.passage, "passage-1", height: 2.44)
        let imported = opening(.door, "door-1", height: 2.03)
        let height = UnconfirmedValue.height(openingID: "door-1")
        let keeping = try redrawn(was, as: now, imported: imported, choices: RoomUpdateChoices(keepOld: [height: true]))
        #expect(keeping.issues.isEmpty && keeping.room.opening("door-1")?.height == 2.1)
        #expect(!RoomUpdateText.openings(keeping).contains { $0.contains("cut") })
        let taking = try redrawn(was, as: now, imported: imported)
        #expect(taking.conflicts.map(\.value) == [height] && taking.issues.isEmpty, "\(taking.issues)")
        #expect(abs(try #require(taking.room.opening("door-1")).height - 2.39) < 1e-9)
        #expect(RoomUpdateText.openings(taking).contains { $0.contains("MagicPlan's 8′ 0″ is cut") })
    }

    /// The owner's sill stands, and the window reaches from it to the owner's ceiling.
    @Test func anUnmeasuredWindowUpToTheCeilingKeepsTheOwnersSill() throws {
        let plan = try redrawn(
            opening(.window, "window-1", sill: 0.95, height: 1.2),
            as: opening(.window, "window-1", sill: 0.9, height: 1.54),
            imported: opening(.window, "window-1", sill: 0.9, height: 1.2),
            unconfirmed: [.height(openingID: "window-1")])
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let window = try #require(plan.room.opening("window-1"))
        #expect(window.sillHeight == 0.95 && abs(window.height - 1.44) < 1e-9)
    }

    @Test func anUnmeasuredSillTakesMagicPlansQuietly() throws {
        var setup = try setUp()
        let window = try westWindow(setup.old)
        let index = try #require(setup.old.openings.firstIndex { $0.id == window.id })
        setup.old.openings[index].sillHeight = 0.9
        let newSill = try westWindow(setup.found.room).sillHeight
        let plan = plan(setup, unconfirmed: [.sill(openingID: window.id)])
        #expect(!plan.conflicts.contains { $0.value == .sill(openingID: window.id) })
        #expect(abs(try #require(plan.room.opening(window.id)).sillHeight - newSill) < 1e-9)
        // MagicPlan has an edited value now, so nothing is left to measure.
        #expect(!plan.unconfirmed.contains(.sill(openingID: window.id)))
    }

    @Test func theSameCeilingStaysConfirmed() throws {
        var setup = try setUp()
        setup.found.room.ceilingHeight = setup.old.ceilingHeight
        for index in setup.found.room.walls.indices { setup.found.room.walls[index].height = setup.old.ceilingHeight }
        setup.found.unconfirmed = [.ceiling]
        let plan = plan(setup)
        #expect(plan.ceiling == nil)
        #expect(!plan.unconfirmed.contains(.ceiling))
        #expect(self.plan(setup, unconfirmed: [.ceiling]).unconfirmed.contains(.ceiling))
    }

    @Test func aPeakBelowTheNewCeilingIsDroppedAndNamed() throws {
        var setup = try setUp()
        setup.old.ceilingPeakHeight = setup.old.ceilingHeight + 0.02
        let plan = plan(setup, choices: RoomUpdateChoices(keepOld: [.ceiling: false]))
        #expect(plan.room.ceilingPeakHeight == nil)
        #expect(plan.dropped.contains { $0.what == "the ceiling's highest point" })
    }

    @Test func featuresStartUncheckedAndAcceptedOnesBecomeFixedFeatures() throws {
        let setup = try setUp()
        #expect(plan(setup).room.fixedFeatures.isEmpty)
        let plan = plan(setup, choices: accepting(setup))
        #expect(plan.room.fixedFeatures.map(\.id) == ["fireplace-1", "radiator-1"])
        #expect(plan.accepted.count == 2)
        let radiator = try #require(setup.reading.proposals.first { $0.feature.kind == .radiator })
        var choices = accepting(setup)
        choices.features[radiator.id] = false
        let without = self.plan(setup, choices: choices)
        #expect(without.room.fixedFeatures.map(\.id) == ["fireplace-1"])
        #expect(without.features.contains(.notBroughtIn(proposal: radiator.id)))
    }

    @Test func theReviewSaysWhereEachFeatureLands() throws {
        let setup = try setUp()
        let plan = plan(setup, choices: accepting(setup))
        let parts = RoomUpdateText.features(plan)
        let fireplace = try #require(parts.first { $0.hasPrefix("+ Fireplace") })
        let north = try wall(plan.room, z: 0)
        #expect(fireplace.contains("against \(north.id), "))
        let radiator = try #require(parts.first { $0.hasPrefix("+ Radiator") })
        #expect(radiator.contains("against wall-1, "))
    }

    /// Until the owner checks the box that offers MagicPlan's (decision 1726).
    @Test func aConfirmedFeatureKeepsItsFootprintAndHeight() throws {
        var setup = try setUp()
        let fireplace = try #require(setup.reading.proposals.first { $0.feature.kind == .fireplace })
        var near = fireplace.feature
        near.id = "fireplace-1"
        near.footprint = OrientedBox(
            center: near.footprint.center + Vec2(x: 0.06, z: 0), width: 1.2, depth: 0.4, yawDegrees: 0)
        near.origin = .annotated
        near.height = 1.2
        let column = FixedFeature(
            id: "column-1", kind: .column,
            footprint: OrientedBox(center: Vec2(x: 3, z: 2.5), width: 0.3, depth: 0.3, yawDegrees: 0), height: 2.44,
            blocksFloor: true, origin: .annotated)
        setup.old.fixedFeatures = [near, column]
        var choices = accepting(setup)
        choices.features[fireplace.id] = nil
        let plan = plan(setup, choices: choices)
        #expect(plan.room.fixedFeatures.map(\.id) == ["fireplace-1", "column-1", "radiator-1"])
        let moved = try #require(plan.room.fixedFeatures.first { $0.id == "fireplace-1" })
        #expect(moved.footprint == near.footprint && abs(moved.height - 1.2) < 1e-9 && moved.origin == .annotated)
        #expect(plan.features.contains(.onlyInDrawingRoom(featureID: "column-1")))
        #expect(plan.features.contains(.notBroughtIn(proposal: fireplace.id)))
        let taken = self.plan(setup, choices: accepting(setup))
        #expect(taken.features.contains { if case .moved("fireplace-1", _, _) = $0 { true } else { false } })
        let theirs = try #require(taken.proposals.first { $0.id == fireplace.id }).feature
        let after = try #require(taken.room.fixedFeature("fireplace-1"))
        #expect(after.footprint == theirs.footprint && after.height == theirs.height)
    }

    @Test func anUnplacedProposalNeverClaimsAnOldFeature() throws {
        var setup = try setUp()
        let index = try #require(setup.reading.proposals.firstIndex { $0.feature.kind == .fireplace })
        var old = setup.reading.proposals[index].feature
        old.id = "fireplace-1"
        setup.old.fixedFeatures = [old]
        setup.reading.proposals[index].placement = .noPosition
        let plan = plan(setup, choices: accepting(setup))
        // The plan still has it, so it stays and the review says why (decision 1375).
        #expect(plan.features.contains(.keptUnplaced(featureID: "fireplace-1", placement: .noPosition)))
        #expect(plan.room.fixedFeature("fireplace-1") == old)
    }

    // MARK: Order and IDs (decisions 1053 and 1054)

    @Test func carriedCoveringsAndFinishesAreSortedIntoTheNewOrder() throws {
        var setup = try setUp()
        let shade = WindowCovering(type: .roller, source: .lab)
        let paint = SurfaceFinish(kind: .paint, source: .lab)
        let west = try #require(setup.old.walls.first { abs($0.start.x) < 1e-6 && abs($0.end.x) < 1e-6 })
        let north = try wall(setup.old, z: 0)
        // The door's glass lets it take a covering too.
        let door = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        setup.old.openings[door].glazed = true
        let window = try westWindow(setup.old)
        setup.old.coverings = [window.id, "door-1"].map { OpeningCovering(openingID: $0, covering: shade) }
        setup.old.surfaces = RoomSurfaces(
            wallFinishes: [north.id, west.id].map { WallFinish(wallID: $0, finish: paint) })
        // The new plan starts its outline, and so its walls and openings, at another corner.
        setup.found.room.outline = Array(setup.found.room.outline[3...] + setup.found.room.outline[..<3])
        setup.found.room = try #require(Optional(setup.found.room.normalized().room))
        let plan = plan(setup)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let order = plan.room.openings.map(\.id)
        #expect(plan.room.coverings?.map(\.openingID) == order.filter { ["door-1", window.id].contains($0) })
        let walls = plan.room.walls.map(\.id)
        #expect(plan.room.surfaces?.wallFinishes.map(\.wallID) == walls.filter { [north.id, west.id].contains($0) })
    }

    @Test func newIDsStartAboveEveryIDUsed() throws {
        let setup = try setUp()
        let plan = plan(setup, usedIDs: ["door-7", "wall-12", "fireplace-3"], choices: accepting(setup))
        #expect(plan.correspondence.addedOpenings == ["door-8"])
        #expect(plan.walls.contains(.added(wallID: "wall-13")))
        #expect(plan.room.fixedFeatures.map(\.id).contains("fireplace-4"))
    }

    @Test func duplicateUIDsMatchNeither() throws {
        var setup = try setUp()
        let door = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        let window = try westWindow(setup.old)
        let windowIndex = try #require(setup.old.openings.firstIndex { $0.id == window.id })
        setup.old.openings[windowIndex].sourceUID = setup.old.openings[door].sourceUID
        let plan = plan(setup)
        #expect(
            !plan.correspondence.matchedOpenings.contains("door-1")
                || plan.correspondence.matchedByPosition.contains("door-1"))
        #expect(
            !plan.correspondence.matchedOpenings.contains(window.id)
                || plan.correspondence.matchedByPosition.contains(window.id))
    }

    @Test func aRoomMovedOnItsFloorAlignsByItsOpenings() throws {
        var setup = try setUp()
        // MagicPlan moved the room 3 m along its floor.
        var matrix = try #require(setup.found.room.provenance.worldFromRoom)
        matrix[12] += 3
        setup.found.room.provenance.worldFromRoom = matrix
        let plan = plan(setup)
        #expect(plan.correspondence.alignment == .openings)
        #expect(plan.issues.isEmpty)
        #expect(RoomUpdateText.walls(plan).first == "aligned by its openings: the room moved on its floor in MagicPlan")
        // Moved 30 m and without an opening both name by uid, it is refused, with words.
        for index in setup.found.room.openings.indices { setup.found.room.openings[index].sourceUID = nil }
        matrix[12] += 27
        setup.found.room.provenance.worldFromRoom = matrix
        let refused = self.plan(setup)
        #expect(refused.correspondence.alignment == .none)
        #expect(refused.issues.first?.path == "/update")
    }

    /// Moved 20 cm, the room is said to have moved, no wall is replaced and a layout stays as it is (decision 1956).
    @Test func aRoomMovedALittleOnItsFloorIsSaidToHaveMoved() throws {
        var setup = try setUp()
        setup.found.room = setup.old
        var matrix = try #require(setup.found.room.provenance.worldFromRoom)
        matrix[12] += 0.2
        setup.found.room.provenance.worldFromRoom = matrix
        let plan = plan(setup)
        #expect(plan.correspondence.alignment == .openings && plan.issues.isEmpty, "\(plan.issues)")
        #expect(RoomUpdateText.walls(plan).first == "aligned by its openings: the room moved on its floor in MagicPlan")
        #expect(plan.room.walls == setup.old.walls)
        let layout = SyntheticMagicPlanUpdate.sampleLayouts(for: setup.old)[0].layout
        #expect(
            RoomUpdateLayouts.check([("good", .success(layout))], taken: ["good"], plan: plan).map(\.fate) == [.kept])
    }

    /// A window's measured sill does not become the sill of the door MagicPlan made of it, nor a door's a window's; what
    /// the owner measured is named (decision 1957).
    @Test func aWindowMadeADoorTakesMagicPlansSillAndHeight() throws {
        let window = opening(.window, "window-1", sill: 0.9, height: 1.2)
        let door = opening(.door, "door-9", height: 2.03)
        for imported in [opening(.window, "window-1", sill: 0.8, height: 1.2), nil] {
            let plan = try redrawn(window, as: door, imported: imported)
            #expect(plan.issues.isEmpty && plan.conflicts.isEmpty, "\(plan.issues) \(plan.conflicts)")
            let made = try #require(plan.room.opening("window-1"))
            #expect(made.kind == .door && made.sillHeight == 0 && made.height == 2.03)
            // Without `imported` the value is MagicPlan's own, which nobody measured.
            let named = plan.dropped.contains(
                DroppedAnswer(what: "window-1's sill", why: "MagicPlan made it a door"))
            #expect(named == (imported != nil), "\(plan.dropped)")
        }
        let measured = opening(.door, "door-1", height: 2.1)
        let plan = try redrawn(
            measured, as: opening(.window, "window-9", sill: 0.8, height: 1.3),
            imported: opening(.door, "door-1", height: 2.03))
        #expect(plan.issues.isEmpty && plan.conflicts.isEmpty, "\(plan.issues) \(plan.conflicts)")
        let made = try #require(plan.room.opening("door-1"))
        #expect(made.kind == .window && made.sillHeight == 0.8 && made.height == 1.3)
        #expect(plan.dropped.contains(DroppedAnswer(what: "door-1's height", why: "MagicPlan made it a window")))
    }

    /// A window made a full-height door is cut under the owner's lower ceiling (decisions 1577 and 1957).
    @Test func aWindowMadeAFullHeightDoorIsCutToTheCeiling() throws {
        let plan = try redrawn(
            opening(.window, "window-1", sill: 0.05, height: 2.3), as: opening(.door, "door-9", height: 2.44))
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(abs(try #require(plan.room.opening("window-1")).height - 2.39) < 1e-9)
    }

    @Test func aDoorMagicPlanMadeAPassageIsNamed() throws {
        var setup = try setUp()
        let previous = PreviousImport(room: setup.old, sharesIDs: true)
        let raw = try #require(
            setup.found.room.openings.firstIndex { $0.sourceUID == (try? door(setup.old))?.sourceUID })
        setup.found.room.openings[raw].kind = .passage
        let index = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        setup.old.openings[index].glazed = true
        let plan = plan(setup, previous: previous)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(try door(plan.room).kind == .passage)
        // Its glass goes with the door, and is named (decision 1580).
        #expect(plan.dropped.contains(DroppedAnswer(what: "door-1's glass", why: "MagicPlan made it a passage")))
        #expect(plan.openings.contains(.kindChanged(openingID: "door-1", from: .door, to: .passage)))
        // Without an earlier import to compare, the owner's door stands, and the difference is named.
        let kept = self.plan(setup)
        #expect(try door(kept.room).kind == .door)
        #expect(kept.carried.contains("door-1 as a door, though MagicPlan calls it a passage"))
    }

    @Test func aGlassDoorMagicPlanMadeAWindowIsNamed() throws {
        var setup = try setUp()
        let index = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        setup.old.openings[index].glazed = true
        let uid = setup.old.openings[index].sourceUID
        let raw = try #require(setup.found.room.openings.firstIndex { $0.sourceUID == uid })
        setup.found.room.openings[raw].kind = .window
        let plan = plan(setup)
        #expect(try door(plan.room).kind == .window)
        #expect(plan.dropped.contains(DroppedAnswer(what: "door-1's glass", why: "MagicPlan made it a window")))
    }

    @Test func aRoomThatWouldNotValidateSaysWhy() throws {
        var setup = try setUp()
        setup.old.ceilingHeight = 2.0
        for index in setup.old.walls.indices { setup.old.walls[index].height = 2.0 }
        setup.old.openings = setup.old.openings.map { opening in
            var opening = opening
            opening.height = min(opening.height, 2.0 - opening.sillHeight)
            return opening
        }
        let plan = plan(setup, choices: RoomUpdateChoices(keepOld: [.ceiling: true]))
        #expect(abs(plan.room.ceilingHeight - 2.0) < 1e-9)
        #expect(!plan.issues.isEmpty)
    }

    @Test func aKeptOpeningWithAnotherUIDDisagreesAndARemovedOneDoesNot() throws {
        var setup = try setUp()
        let index = try #require(setup.old.openings.firstIndex { $0.id == "door-1" })
        // The same door in the same place, but MagicPlan now gives it another uid.
        setup.old.openings[index].sourceUID = "a17e9999.00009999"
        let plan = plan(setup)
        #expect(plan.openingAgreement == OpeningAgreement(agree: 1, removed: 1, disagree: 1))
    }

    // MARK: Closets (decision 1324)

    /// The hall as MagicPlan finds it, its doors with uids, its east wall `east` meters from the west one.
    private func foundHall(east: Double = 6, without gone: String? = nil) throws -> Room {
        var room = ClosetSamples.hall()
        room.openings.removeAll { $0.id == gone }
        for index in room.openings.indices { room.openings[index].sourceUID = "uid-\(room.openings[index].id)" }
        room.outline = room.outline.map { Vec2(x: $0.x > 1 ? east : 0, z: $0.z) }
        for index in room.walls.indices {
            room.walls[index].start = room.outline[index]
            room.walls[index].end = room.outline[(index + 1) % room.outline.count]
        }
        return try room.validated()
    }

    private func houseHall() throws -> Room {
        try foundHall().answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
    }

    private func closetPlan(
        _ old: Room, from new: Room, previous: Room? = nil, contents: ClosetContents = [:],
        unconfirmed: [UnconfirmedValue] = [], choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        let found = FoundRoom(
            name: new.name, floor: nil, proposals: .none, ceilingSource: nil, unconfirmed: [], issues: [], room: new,
            log: ExtractionLog(), status: .pending)
        return RoomUpdatePlan.make(
            old: old, oldUnconfirmed: unconfirmed, previous: previous.map { PreviousImport(room: $0, sharesIDs: true) },
            found: found, reading: .none, match: RoomUpdateMatch(foundIndex: 0, slug: old.id, how: .sourceUID),
            closetContents: contents, choices: choices)
    }

    @Test func anUnchangedRoomKeepsItsCloset() throws {
        let old = try houseHall()
        let plan = closetPlan(old, from: try foundHall())
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.room.closets == old.closets && plan.room.closets?.count == 1)
        #expect(plan.closetsCarried == ["closet-1"] && plan.dropped.isEmpty)
        #expect(plan.room.opening("door-6")?.kind == .closetDoor && plan.room.opening("door-7")?.kind == .closetDoor)
        #expect(plan.room.schemaVersion == 10)
        #expect(RoomUpdateText.closets(madeUpReview(of: plan)) == ["unchanged: closet-1"])
        #expect(!RoomUpdateText.answers(plan).contains { $0.contains("closet") })
    }

    /// Both the closet's ceiling and its shape, beside one of the room's own values.
    @Test func aClosetConflictIsNotUnderAnswers() throws {
        var plan = closetPlan(try houseHall(), from: try foundHall())
        plan.before.closets?[0].name = "Made-up Walk-in"
        let old = try #require(plan.before.closets?.first)
        var new = old
        new.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 7.5, z: 0), Vec2(x: 7.5, z: 3), Vec2(x: 6.12, z: 3)]
        plan.closetConflicts = [
            ClosetShapeConflict(closetID: "closet-1", old: old, new: new, keepsOld: false, keepsOldByDefault: false)
        ]
        plan.conflicts = [
            ValueConflict(value: .ceiling, old: 2.44, new: 2.5, keepsOld: true, keepsOldByDefault: true),
            ValueConflict(
                value: .closetCeiling(closetID: "closet-1"), old: 2.44, new: 2.6, keepsOld: true,
                keepsOldByDefault: true),
        ]
        let feet = Length.feetAndInches
        let answers = RoomUpdateText.answers(plan).filter { $0.contains("yours") }
        #expect(answers == ["the ceiling: yours \(feet(2.44)), MagicPlan's \(feet(2.5)) (yours kept)"])
        let closets = RoomUpdateText.closets(madeUpReview(of: plan))
        let shapes = "yours \(feet(3)) × \(feet(2)), MagicPlan's \(feet(3)) × \(feet(1.38))"
        #expect(
            closets == [
                "unchanged: Made-up Walk-in", "Made-up Walk-in's shape: \(shapes) (MagicPlan's kept)",
                "Made-up Walk-in's ceiling: yours \(feet(2.44)), MagicPlan's \(feet(2.6)) (yours kept)",
            ])
    }

    /// A closet stored lower than its doors is carried as it is: only adding or changing one asks (decision 1430).
    @Test func aStoredClosetLowerThanItsDoorIsCarried() throws {
        var old = try houseHall()
        old.closets?[0].ceilingHeight = 1.93
        old = try old.validated()
        let plan = closetPlan(old, from: try foundHall())
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.closetsCarried == ["closet-1"] && plan.dropped.isEmpty)
        #expect(plan.room.closets == old.closets)
    }

    @Test func aPassageMagicPlanMadeADoorIsAClosetDoorAgain() throws {
        var previous = try foundHall()
        let index = try #require(previous.openings.firstIndex { $0.id == "door-7" })
        previous.openings[index].kind = .passage
        let old = try previous.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        #expect(old.opening("door-7")?.kind == .passage)
        let plan = closetPlan(old, from: try foundHall(), previous: previous)
        #expect(plan.closetsCarried == ["closet-1"] && plan.issues.isEmpty)
        #expect(plan.room.opening("door-7")?.kind == .closetDoor)
        #expect(plan.openings.contains(.kindChanged(openingID: "door-7", from: .passage, to: .closetDoor)))
    }

    @Test func aClosetWhoseDoorIsGoneKeepsItsOtherDoor() throws {
        let old = try houseHall()
        let plan = closetPlan(old, from: try foundHall(without: "door-6"))
        #expect(plan.issues.isEmpty && plan.closetsCarried == ["closet-1"] && plan.dropped.isEmpty)
        let closet = try #require(old.closets?.first)
        #expect(plan.closets == [.changed(closetID: "closet-1", from: closet)])
        #expect(plan.room.closets?[0].openingIDs == ["door-7"] && plan.room.closets?[0].outline == closet.outline)
        #expect(plan.room.opening("door-7")?.kind == .closetDoor)
    }

    @Test func aClosetWhoseDoorIsNowAWindowKeepsItsOtherDoor() throws {
        var new = try foundHall()
        let index = try #require(new.openings.firstIndex { $0.id == "door-6" })
        new.openings[index].kind = .window
        let plan = closetPlan(try houseHall(), from: new)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.room.closets?.map(\.openingIDs) == [["door-7"]])
    }

    /// Its items are counted once each, whichever layouts they stand in.
    @Test func aClosetInMagicPlansShapeWithNoDoorLeftIsDroppedAndNamed() throws {
        var old = try houseHall()
        old.closets?[0].origin = .detected
        old.closets?[0].sourceUID = "uid-closet"
        var new = try foundHall()
        new.openings.removeAll { $0.id != "door-1" }
        let plan = closetPlan(
            old, from: new, contents: ["closet-1": ["good": ["dresser-1", "shoe-rack-1"], "other": ["dresser-1"]]])
        #expect(plan.issues.isEmpty && plan.room.closets == nil && plan.closetsCarried.isEmpty)
        #expect(
            plan.closets == [.dropped(closetID: "closet-1", why: "door-6 and door-7 are no longer in the room")])
        #expect(plan.dropped.isEmpty)
        let contents = ["closet-1": ["good": ["dresser-1", "shoe-rack-1"], "other": ["dresser-1"]]]
        #expect(
            RoomUpdateText.closets(madeUpReview(of: plan, contents: contents)) == [
                "closet-1 will be removed: door-6 and door-7 are no longer in the room; 2 items stand in it"
            ])
    }

    /// A closet without a uid is the owner's drawing, so it goes with its doors.
    @Test func aDrawnClosetGoesWithItsWall() throws {
        let plan = closetPlan(try houseHall(), from: try foundHall(east: 6.5))
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        guard case .movedWithDoor("closet-1", let distance) = plan.closets.first else {
            Issue.record("not moved: \(plan.closets)")
            return
        }
        #expect(abs(distance - 0.5) < 0.001)
        #expect(plan.room.closets?[0].outline.map(\.x).min().map { abs($0 - 6.62) < 0.001 } == true)
    }

    /// A closet refused for anything but its place says what is wrong with it.
    @Test func aClosetWhoseIDIsTakenIsBlockedForThat() throws {
        var old = try houseHall()
        old.closets?[0].id = "door-1"
        let plan = closetPlan(old, from: try foundHall())
        #expect(plan.room.closets == nil)
        let why = "its ID is 'door-1', already the ID of an opening, wall or fixed feature of the room"
        #expect(plan.closets == [.blocked(closetID: "door-1", why: why)] && plan.blockedClosets == ["door-1"])
        #expect(
            RoomUpdateText.closets(madeUpReview(of: plan)) == [
                "door-1, which is yours, has no place in the updated room: \(why). Remove it to update the room."
            ])
        let overlap = ValidationIssue(
            path: "/closets/1/outline", problem: "reaches into closet 'closet-1' by more than 0.02 m")
        #expect(
            RoomUpdatePlan.closetReason([overlap])
                == "its outline reaches into closet 'closet-1' by more than 0′ 1″")
    }

    /// Both drawn by the owner, or the first of the two MagicPlan's.
    @Test(arguments: [false, true])
    func updateNeverSilentlyLosesACloset(firstIsMagicPlans: Bool) throws {
        // Two closets, one behind each door.
        var near = ClosetSamples.hallCloset()
        near.openingIDs = ["door-6"]
        near.outline = [Vec2(x: 6.12, z: 1.5), Vec2(x: 8.12, z: 1.5), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)]
        var far = near
        far.openingIDs = ["door-7"]
        far.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 1.45), Vec2(x: 6.12, z: 1.45)]
        var old = try foundHall().answering(.addCloset(near, door: nil)).answering(.addCloset(far, door: nil))
        #expect(old.closets?.map(\.id) == ["closet-1", "closet-2"])
        if firstIsMagicPlans {
            old.closets?[0].origin = .detected
            old.closets?[0].sourceUID = "uid-closet"
        }
        let cases: [(new: Room, carried: [String])] = [
            (try foundHall(), ["closet-1", "closet-2"]), (try foundHall(without: "door-6"), ["closet-2"]),
            (try foundHall(without: "door-7"), ["closet-1"]),
            // MagicPlan's closet does not follow its door, so the wall moved into it.
            (try foundHall(east: 6.5), firstIsMagicPlans ? ["closet-2"] : ["closet-1", "closet-2"]),
        ]
        for (new, carried) in cases {
            let plan = closetPlan(old, from: new)
            let dropped = plan.closets.compactMap { if case .dropped(let id, _) = $0 { id } else { nil } }
            #expect(plan.closetsCarried == carried && plan.room.closets?.map(\.id) ?? [] == carried)
            #expect((carried + plan.blockedClosets + dropped).sorted() == ["closet-1", "closet-2"])
            #expect(dropped == (firstIsMagicPlans && !carried.contains("closet-1") ? ["closet-1"] : []))
            let lines = RoomUpdateText.closets(madeUpReview(of: plan))
            #expect(plan.blockedClosets.allSatisfy { id in lines.contains { $0.hasPrefix("\(id), which is yours, ") } })
            #expect(dropped.allSatisfy { id in lines.contains { $0.hasPrefix("\(id) will be removed: ") } })
            #expect(["closet-1", "closet-2"].allSatisfy { id in lines.contains { $0.contains(id) } }, "\(lines)")
            #expect(plan.issues.isEmpty, "\(plan.issues)")
        }
    }

    @Test func aMainEntryIntoACarriedClosetIsDroppedAndNamed() throws {
        var previous = try foundHall()
        let index = try #require(previous.openings.firstIndex { $0.id == "door-7" })
        previous.openings[index].kind = .passage
        var old = try previous.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        // Validation refuses such a room (decision 1311); an update must not pass one on.
        old.mainEntryID = "door-7"
        let plan = closetPlan(old, from: previous, previous: previous)
        #expect(plan.closetsCarried == ["closet-1"] && plan.room.mainEntryID == nil)
        #expect(plan.dropped == [DroppedAnswer(what: "the main entry, door-7", why: "it leads only into closet-1")])
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        // The hall's own way in stays the main entry beside the closet.
        old.mainEntryID = "door-1"
        let kept = closetPlan(old, from: previous, previous: previous)
        #expect(kept.room.mainEntryID == "door-1" && kept.closetsCarried == ["closet-1"] && kept.dropped.isEmpty)
    }
}
