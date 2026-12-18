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
        _ setup: Setup, unconfirmed: [UnconfirmedValue] = [], choices: RoomUpdateChoices = .defaults
    ) -> RoomUpdatePlan {
        RoomUpdatePlan.make(
            old: setup.old, oldUnconfirmed: unconfirmed, found: setup.found, reading: setup.reading,
            match: RoomUpdateMatch(foundIndex: 0, slug: setup.old.id, how: .sourceUID), choices: choices)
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
        #expect(plan.room.roomType == .livingRoom && plan.carried.contains("the room's type"))
        #expect(plan.room.provenance.worldFromRoom == setup.old.provenance.worldFromRoom)
        #expect(plan.room.sourceUID == SyntheticMagicPlanUpdate.roomUID)
        #expect(plan.ceiling.map { abs($0.new - $0.old - 0.05) < 1e-9 } == true)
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
        #expect(plan.carried.contains("door-1 as a passage"))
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
        setup.old.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: piece.id, finish: .init(kind: .paint, source: .lab))
        ])
        let plan = plan(setup)
        #expect(plan.room.surfaces == nil)
        #expect(
            plan.finishesDropped == [DroppedAnswer(what: "\(piece.id)'s finish", why: "the wall merged with another")])
        #expect(plan.walls.contains { if case .merged = $0 { true } else { false } })
    }

    @Test func aChangedSillTheOwnerMayHaveMeasuredIsAConflict() throws {
        var setup = try setUp()
        let window = try westWindow(setup.old)
        let index = try #require(setup.old.openings.firstIndex { $0.id == window.id })
        setup.old.openings[index].sillHeight = 0.9
        let byDefault = plan(setup)
        let conflict = try #require(byDefault.conflicts.first { $0.value == .sill(openingID: window.id) })
        #expect(abs(conflict.old - 0.9) < 1e-9 && !conflict.keepsOld)
        #expect(abs(try #require(byDefault.room.opening(window.id)).sillHeight - conflict.new) < 1e-9)
        let keeping = plan(setup, choices: RoomUpdateChoices(keepOldValues: [.sill(openingID: window.id)]))
        #expect(abs(try #require(keeping.room.opening(window.id)).sillHeight - 0.9) < 1e-9)
        #expect(!keeping.unconfirmed.contains(.sill(openingID: window.id)))
        #expect(keeping.conflicts.first { $0.value == .sill(openingID: window.id) }?.keepsOld == true)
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
        let plan = plan(setup)
        #expect(plan.room.ceilingPeakHeight == nil)
        #expect(plan.dropped.contains { $0.what == "the ceiling's highest point" })
    }

    @Test func checkedFeaturesBecomeFixedFeatures() throws {
        let setup = try setUp()
        let plan = plan(setup)
        #expect(plan.room.fixedFeatures.map(\.id) == ["fireplace-1", "radiator-1"])
        #expect(plan.accepted.count == 2)
        let radiator = try #require(setup.reading.proposals.first { $0.feature.kind == .radiator })
        let without = self.plan(setup, choices: RoomUpdateChoices(features: [radiator.id: false]))
        #expect(without.room.fixedFeatures.map(\.id) == ["fireplace-1"])
        #expect(without.features.contains(.notBroughtIn(proposal: radiator.id)))
    }

    @Test func anExistingFeatureIsMovedNotDuplicatedAndAHandAddedOneStays() throws {
        var setup = try setUp()
        let fireplace = try #require(setup.reading.proposals.first { $0.feature.kind == .fireplace })
        var near = fireplace.feature
        near.id = "fireplace-1"
        near.footprint.center = near.footprint.center + Vec2(x: 0.1, z: 0) - Vec2(x: 0.04, z: 0)
        near.origin = .annotated
        near.height = 1.2
        let column = FixedFeature(
            id: "column-1", kind: .column,
            footprint: OrientedBox(center: Vec2(x: 3, z: 2.5), width: 0.3, depth: 0.3, yawDegrees: 0), height: 2.44,
            blocksFloor: true, origin: .annotated)
        setup.old.fixedFeatures = [near, column]
        let plan = plan(setup)
        #expect(plan.room.fixedFeatures.map(\.id) == ["fireplace-1", "column-1", "radiator-1"])
        let moved = try #require(plan.room.fixedFeatures.first { $0.id == "fireplace-1" })
        #expect(abs(moved.height - 1.2) < 1e-9 && moved.origin == .annotated)
        #expect(plan.features.contains(.onlyInDrawingRoom(featureID: "column-1")))
        #expect(plan.features.contains { if case .moved("fireplace-1", _, _) = $0 { true } else { false } })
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
        let plan = plan(setup, choices: RoomUpdateChoices(keepOldValues: [.ceiling]))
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
}
