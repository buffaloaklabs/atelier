import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A room update and the room's cabinets (decision 1375), over the made-up before and after plans with cabinets.
struct CabinetUpdateTests {
    private typealias UID = SyntheticMagicPlanUpdate.CabinetUID

    /// The house room imported from the before plan with its three cabinets, and the after plan's room and features.
    private struct Setup {
        var old: Room
        var found: FoundRoom
        var reading: FeatureReading

        func index(_ uid: String) throws -> Int {
            try #require(old.fixedFeatures.firstIndex { $0.sourceUID == uid })
        }

        func proposal(_ uid: String) throws -> Int {
            try #require(reading.proposals.firstIndex { $0.feature.sourceUID == uid })
        }
    }

    private let navy = SurfaceFinish(kind: .paint, name: "Hale Navy", source: .lab)
    private let oak = SurfaceFinish(kind: .wood, name: "White Oak", source: .lab)
    private let green = SurfaceFinish(kind: .paint, name: "Made-up Green", source: .lab)

    private func setUp() throws -> Setup {
        let pair = try SyntheticMagicPlanUpdate.pair(
            of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
        let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
        func read(_ export: SyntheticMagicPlanExport) throws -> (MagicPlanImport.Found, FeatureReading) {
            let data = Data(export.planXML().utf8)
            let found = try importer.importPlan(planXML: data).rooms[0]
            return (found, FeatureReading.read(planXML: data, rooms: [found])[0])
        }
        let (before, beforeReading) = try read(pair.before)
        var old = beforeReading.adding(Set(beforeReading.proposals.map(\.id)), to: before.extracted.room)
        old.id = "made-up-living"
        old = try old.validated()
        #expect(old.fixedFeatures.map(\.id) == ["baseCabinet-1", "baseCabinet-2", "baseCabinet-3"])
        let (after, reading) = try read(pair.after)
        let found = FoundRoom(
            name: after.extracted.room.name, floor: after.floor, proposals: after.proposals,
            ceilingSource: after.ceilingSource, unconfirmed: after.unconfirmed, issues: after.issues,
            room: after.extracted.room, log: after.extracted.log, status: .pending)
        return Setup(old: old, found: found, reading: reading)
    }

    /// The update with every placed proposal brought in, or those `accepting` alone.
    private func plan(
        _ setup: Setup, accepting: Set<String>? = nil, keepOld: [UnconfirmedValue: Bool] = [:],
        removals: [String: Bool] = [:], gone: RoomUpdateChoices.GoneFeatures = .removeUnlessRedrawn,
        facing: [String: [String]] = [:]
    ) -> RoomUpdatePlan {
        let features = setup.reading.proposals.map { ($0.id, accepting?.contains($0.id) ?? true) }
        return RoomUpdatePlan.make(
            old: setup.old, oldUnconfirmed: [], found: setup.found, reading: setup.reading,
            match: RoomUpdateMatch(foundIndex: 0, slug: setup.old.id, how: .sourceUID), facing: facing,
            choices: RoomUpdateChoices(
                keepOld: keepOld, features: Dictionary(uniqueKeysWithValues: features), removals: removals,
                gone: gone))
    }

    private func feature(_ uid: String, in plan: RoomUpdatePlan) throws -> FixedFeature {
        try #require(plan.room.fixedFeatures.first { $0.sourceUID == uid })
    }

    /// A made-up wall cabinet over the kept base cabinet, `height` tall, its bottom at `elevation`.
    private func wallCabinet(
        id: String = "", over base: FixedFeature, height: Double = 0.762, elevation: Double? = 1.372,
        uid: String? = "a17e0301.00000301"
    ) -> FixedFeature {
        FixedFeature(
            id: id, kind: .wallCabinet,
            footprint: OrientedBox(
                center: base.footprint.center - base.footprint.forward * 0.15, width: 0.5, depth: 0.3,
                yawDegrees: base.footprint.yawDegrees), height: height, blocksFloor: false, origin: .inferred,
            elevation: elevation, sourceUID: uid)
    }

    private func propose(_ feature: FixedFeature, in setup: inout Setup) {
        setup.reading.proposals.append(
            FeatureProposal(
                id: feature.sourceUID ?? "made-up", symbol: "wallcabinet", words: "Wall cabinet", feature: feature,
                heightFromFile: true, isExact: true, placement: .placed))
        if let uid = feature.sourceUID { setup.reading.furnitureUIDs.insert(uid) }
    }

    // MARK: Matching

    @Test func aCabinetIsMatchedByItsUIDAcrossAMove() throws {
        let setup = try setUp()
        let plan = plan(setup)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let moved = try feature(UID.moved, in: plan)
        #expect(moved.id == "baseCabinet-2")
        let was = setup.old.fixedFeatures[1].footprint.center
        #expect(abs(moved.footprint.center.distance(to: was) - 1) < 0.001)
        #expect(
            plan.room.fixedFeatures.map(\.id)
                == ["baseCabinet-1", "baseCabinet-2", "fireplace-1", "radiator-1", "baseCabinet-4"])
        #expect(RoomUpdateText.features(plan).contains { $0.hasPrefix("baseCabinet-2 (Base cabinet) moved 3′ 3") })
    }

    @Test func aUIDWinsOverANearerFeatureWhateverTheOrder() throws {
        var setup = try setUp()
        // An old cabinet without a uid stands exactly where the moved one now is, and is listed first.
        let place = try setup.proposal(UID.moved)
        var near = setup.reading.proposals[place].feature
        near.id = "baseCabinet-9"
        near.sourceUID = nil
        setup.old.fixedFeatures.insert(near, at: 0)
        // The proposal just beside it comes first too.
        setup.reading.proposals.reverse()
        let plan = plan(setup)
        #expect(try feature(UID.moved, in: plan).id == "baseCabinet-2")
        #expect(Set(plan.matchedFeatures.values).count == plan.matchedFeatures.count)
    }

    @Test func aMatchedCabinetKeepsBothFinishes() throws {
        var setup = try setUp()
        let index = try setup.index(UID.moved)
        setup.old.fixedFeatures[index].bodyFinish = navy
        setup.old.fixedFeatures[index].counterFinish = oak
        let moved = try feature(UID.moved, in: plan(setup))
        #expect(moved.bodyFinish == navy && moved.counterFinish == oak)
    }

    @Test func anOldBuiltInBecomesABaseCabinetAndKeepsItsID() throws {
        var setup = try setUp()
        let index = try setup.index(UID.kept)
        setup.old.fixedFeatures[index].id = "builtIn-1"
        setup.old.fixedFeatures[index].kind = .builtIn
        setup.old.fixedFeatures[index].sourceUID = nil
        let plan = plan(setup)
        let kept = try feature(UID.kept, in: plan)
        #expect(kept.id == "builtIn-1" && kept.kind == .baseCabinet)
        // Nothing is added twice: the one cabinet new in the plan.
        let added = plan.features.filter { if case .added(_, UID.added) = $0 { true } else { false } }
        #expect(added.count == 1 && plan.room.fixedFeatures.filter { $0.kind == .baseCabinet }.count == 3)
    }

    @Test func aWallCabinetIsNotTheBuiltInUnderIt() throws {
        var setup = try setUp()
        let index = try setup.index(UID.kept)
        setup.old.fixedFeatures[index].kind = .builtIn
        setup.old.fixedFeatures[index].sourceUID = nil
        let base = try setup.proposal(UID.kept)
        let hung = wallCabinet(over: setup.reading.proposals[base].feature)
        setup.reading.proposals.remove(at: base)
        propose(hung, in: &setup)
        let plan = plan(setup)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.room.fixedFeature("baseCabinet-1")?.kind == .builtIn)
        #expect(plan.room.fixedFeature("wallCabinet-1")?.isOverhead == true)
    }

    @Test func aBuiltInWithATopNeverBecomesAKindThatTakesNone() throws {
        var setup = try setUp()
        let index = try setup.index(UID.kept)
        setup.old.fixedFeatures[index].kind = .builtIn
        setup.old.fixedFeatures[index].counterFinish = oak
        let proposal = try setup.proposal(UID.kept)
        setup.reading.proposals[proposal].feature.kind = .wallCabinet
        let plan = plan(setup)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let kept = try feature(UID.kept, in: plan)
        #expect(kept.kind == .builtIn && kept.counterFinish == oak)
    }

    @Test func aConfirmedCabinetKeepsItsFootprint() throws {
        var setup = try setUp()
        let index = try setup.index(UID.kept)
        setup.old.fixedFeatures[index].origin = .annotated
        setup.old.fixedFeatures[index].sourceUID = nil
        setup.old.fixedFeatures[index].height = 0.95
        setup.old.fixedFeatures[index].footprint.width = 0.48
        let proposal = try setup.proposal(UID.kept)
        // Still read as standing, so it matches.
        setup.reading.proposals[proposal].feature.elevation = 0
        setup.reading.proposals[proposal].feature.blocksFloor = false
        var expected = setup.old.fixedFeatures[index]
        expected.sourceUID = UID.kept
        let plan = plan(setup)
        #expect(try feature(UID.kept, in: plan) == expected)
        #expect(RoomUpdateText.features(plan).contains("baseCabinet-1 (Base cabinet) kept where you confirmed it"))
    }

    @Test func anUnconfirmedCabinetTakesThePlansLevel() throws {
        var setup = try setUp()
        let base = setup.old.fixedFeatures[0]
        setup.old.fixedFeatures.append(wallCabinet(id: "wallCabinet-1", over: base, elevation: nil))
        propose(wallCabinet(over: base), in: &setup)
        #expect(plan(setup).room.fixedFeature("wallCabinet-1")?.elevation == 1.372)
    }

    @Test func aFireplaceStillMatchesOnlyAFireplace() throws {
        #expect(FixedFeature.Kind.fireplace.updateFamily == [.fireplace])
        #expect(
            FixedFeature.Kind.builtIn.updateFamily
                == [.builtIn, .baseCabinet, .wallCabinet, .tallCabinet, .island, .shelving])
        var setup = try setUp()
        let fireplace = try #require(setup.reading.proposals.first { $0.feature.kind == .fireplace })
        var builtIn = fireplace.feature
        builtIn.id = "builtIn-7"
        builtIn.kind = .builtIn
        builtIn.sourceUID = nil
        setup.old.fixedFeatures.append(builtIn)
        let plan = plan(setup)
        #expect(plan.features.contains(.onlyInDrawingRoom(featureID: "builtIn-7")))
        #expect(plan.features.contains(.added(featureID: "fireplace-1", proposal: fireplace.id)))
    }

    @Test func aCabinetPutInAnothersPlaceIsItAndTakesItsUID() throws {
        var setup = try setUp()
        let index = try setup.index(UID.kept)
        setup.old.fixedFeatures[index].sourceUID = "a17e0999.00000999"
        setup.old.fixedFeatures[index].bodyFinish = navy
        let kept = try feature(UID.kept, in: plan(setup))
        #expect(kept.id == "baseCabinet-1" && kept.bodyFinish == navy)
    }

    @Test func aMatchLeftUncheckedSaysTheRoomHasIt() throws {
        let plan = plan(try setUp(), accepting: [], removals: ["baseCabinet-3": true])
        #expect(plan.room.fixedFeatures.map(\.id) == ["baseCabinet-1", "baseCabinet-2"])
        let parts = RoomUpdateText.features(plan)
        #expect(parts.contains("Base cabinet: in the room as baseCabinet-1, left as it is"))
        #expect(
            parts.contains {
                $0.hasPrefix("Base cabinet: in the room as baseCabinet-2, 3′ 3") && $0.hasSuffix("as it is")
            })
    }

    // MARK: A run's finish

    @Test func aNewCabinetTakesItsRunsFinish() throws {
        var setup = try setUp()
        for uid in [UID.kept, UID.moved] {
            let index = try setup.index(uid)
            setup.old.fixedFeatures[index].bodyFinish = navy
            setup.old.fixedFeatures[index].counterFinish = oak
        }
        let plan = plan(setup)
        let added = try feature(UID.added, in: plan)
        #expect(added.bodyFinish == navy && added.counterFinish == oak)
        #expect(plan.finishesTaken == [added.id: "Hale Navy with a top in White Oak"])
        #expect(
            RoomUpdateText.features(plan).contains {
                $0.hasSuffix("; takes its run's finish, Hale Navy with a top in White Oak")
            })
        #expect(plan.issues.isEmpty, "\(plan.issues)")
    }

    @Test func aNewCabinetInATwoToneRunTakesNone() throws {
        var setup = try setUp()
        setup.old.fixedFeatures[try setup.index(UID.kept)].bodyFinish = navy
        // One finished and one not is no more one finish than two finishes are.
        for other in [green, nil] {
            setup.old.fixedFeatures[try setup.index(UID.moved)].bodyFinish = other
            let plan = plan(setup)
            #expect(try feature(UID.added, in: plan).bodyFinish == nil && plan.finishesTaken.isEmpty)
        }
    }

    // MARK: Gone from the plan

    @Test func aCabinetGoneFromThePlanIsRemoved() throws {
        var setup = try setUp()
        setup.old.fixedFeatures[try setup.index(UID.gone)].bodyFinish = navy
        // Whether or not the plan's own cabinets are brought in, once the owner checks its box.
        for (accepting, removals) in [(nil, [:]), (Set<String>(), ["baseCabinet-3": true])] {
            let plan = plan(setup, accepting: accepting, removals: removals)
            #expect(plan.features.contains(.removed(featureID: "baseCabinet-3")))
            #expect(plan.room.fixedFeature("baseCabinet-3") == nil)
            #expect(
                RoomUpdateText.features(plan).contains(
                    "baseCabinet-3, finished in Hale Navy: no longer in the plan, removed"))
            #expect(RoomUpdateText.wouldRemove(plan) == "Would remove baseCabinet-3, finished in Hale Navy")
            #expect(RoomUpdateText.removals(plan).map(\.featureID) == ["baseCabinet-3"])
        }
        // Its ID is not given to the cabinet new in the plan.
        #expect(try feature(UID.added, in: plan(setup)).id == "baseCabinet-4")
    }

    /// A cabinet drawn again in MagicPlan has a new uid: nothing goes while the new one is not brought in.
    @Test func aRemovalStartsUncheckedBesideANewCabinetLeftOut() throws {
        var setup = try setUp()
        setup.old.fixedFeatures[try setup.index(UID.gone)].bodyFinish = navy
        let plan = plan(setup, accepting: [])
        #expect(plan.features.contains(.perhapsRedrawn(featureID: "baseCabinet-3")))
        // It keeps its uid, so the next update asks again.
        #expect(plan.room.fixedFeature("baseCabinet-3") == setup.old.fixedFeature("baseCabinet-3"))
        #expect(RoomUpdateText.removals(plan).map(\.featureID) == ["baseCabinet-3"])
        #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [false])
        #expect(RoomUpdateText.wouldRemove(plan) == nil)
        #expect(
            RoomUpdateText.removal(of: "baseCabinet-3", in: plan)
                == "Remove baseCabinet-3, finished in Hale Navy: no longer in the plan. MagicPlan may have redrawn it: "
                + "see the new ones above")
        // Its box says it, so no line beside the boxes does.
        #expect(!RoomUpdateText.featuresWithoutBoxes(plan).contains { $0.contains("baseCabinet-3") })
        // The new one brought in, the removal is checked again.
        let taken = self.plan(setup, accepting: [UID.added])
        #expect(taken.features.contains(.removed(featureID: "baseCabinet-3")))
        #expect(
            RoomUpdateText.removal(of: "baseCabinet-3", in: taken)
                == "Remove baseCabinet-3, finished in Hale Navy: no longer in the plan")
        // `--accept-features` takes it out whatever else is offered.
        let command = self.plan(setup, accepting: [], gone: .remove)
        #expect(command.features.contains(.removed(featureID: "baseCabinet-3")))
    }

    /// Only a new object of the same family may be the one that is gone.
    @Test func anotherKindOrAKnownCabinetLeavesARemovalChecked() throws {
        // The two cabinets the room has are offered unchecked, and are not new.
        var setup = try setUp()
        let added = setup.reading.proposals.remove(at: try setup.proposal(UID.added))
        #expect(plan(setup, accepting: []).features.contains(.removed(featureID: "baseCabinet-3")))
        var fireplace = added
        fireplace.feature.kind = .fireplace
        setup.reading.proposals.append(fireplace)
        #expect(plan(setup, accepting: []).features.contains(.removed(featureID: "baseCabinet-3")))
        setup.reading.proposals.removeLast()
        // A built-in is of the cabinets' family.
        var builtIn = added
        builtIn.feature.kind = .builtIn
        setup.reading.proposals.append(builtIn)
        #expect(plan(setup, accepting: []).features.contains(.perhapsRedrawn(featureID: "baseCabinet-3")))
    }

    /// A cabinet drawn again where the plan cannot place it cannot be brought in, so the old one is not taken out for it.
    @Test(arguments: [FeatureProposal.Placement.outsideRoom, .noPosition])
    func aNewCabinetThePlanCannotPlaceLeavesARemovalUnchecked(placement: FeatureProposal.Placement) throws {
        var setup = try setUp()
        setup.reading.proposals[try setup.proposal(UID.added)].placement = placement
        // Every cabinet that can be brought in is.
        let plan = plan(setup)
        #expect(plan.features.contains(.perhapsRedrawn(featureID: "baseCabinet-3")))
        #expect(plan.room.fixedFeature("baseCabinet-3") == setup.old.fixedFeature("baseCabinet-3"))
        #expect(
            RoomUpdateText.removal(of: "baseCabinet-3", in: plan).hasSuffix(
                ". MagicPlan may have redrawn it: see the new ones above"))
    }

    /// One the room already has, by its uid, is not new when the plan cannot place it any more.
    @Test(arguments: [FeatureProposal.Placement.outsideRoom, .noPosition])
    func aKnownCabinetThePlanCannotPlaceLeavesARemovalChecked(placement: FeatureProposal.Placement) throws {
        var setup = try setUp()
        setup.reading.proposals[try setup.proposal(UID.kept)].placement = placement
        let plan = plan(setup)
        #expect(plan.features.contains(.keptUnplaced(featureID: "baseCabinet-1", placement: placement)))
        #expect(plan.features.contains(.removed(featureID: "baseCabinet-3")))
    }

    @Test func anUncheckedRemovalKeepsIt() throws {
        let setup = try setUp()
        let plan = plan(setup, removals: ["baseCabinet-3": false])
        #expect(plan.features.contains(.keptThoughGone(featureID: "baseCabinet-3", namedBy: [])))
        // It is the owner's from now on, so the next update does not ask again.
        var kept = try #require(setup.old.fixedFeature("baseCabinet-3"))
        kept.sourceUID = nil
        #expect(plan.room.fixedFeature("baseCabinet-3") == kept)
        #expect(RoomUpdateText.wouldRemove(plan) == nil)
        #expect(RoomUpdateText.removals(plan).map(\.isRemoved) == [false])
    }

    @Test func aGoneFeatureALayoutNamesIsKept() throws {
        let plan = plan(
            try setUp(), removals: ["baseCabinet-3": true], facing: ["baseCabinet-3": ["good", "reading-corner"]])
        #expect(plan.room.fixedFeature("baseCabinet-3") != nil)
        let line = "baseCabinet-3: no longer in the plan, kept because good and reading-corner face it"
        #expect(RoomUpdateText.features(plan).contains(line))
        // The owner has no box to uncheck, so the sheet shows the line.
        #expect(RoomUpdateText.removals(plan).isEmpty && RoomUpdateText.featuresWithoutBoxes(plan).contains(line))
    }

    @Test func aCabinetThePlanHasButCannotPlaceIsKeptAndSaysWhy() throws {
        var setup = try setUp()
        let index = try setup.proposal(UID.kept)
        let cases: [(FeatureProposal.Placement?, String)] = [
            (.outsideRoom, "the plan now has it outside the room"),
            (.noPosition, "the plan gives no position for it"),
            (nil, "the plan still has it, but not as a fixed object Drawing Room can place"),
        ]
        for (placement, why) in cases {
            if let placement {
                setup.reading.proposals[index].placement = placement
            } else {
                setup.reading.proposals.remove(at: index)
            }
            let plan = plan(setup)
            #expect(plan.features.contains(.keptUnplaced(featureID: "baseCabinet-1", placement: placement)))
            #expect(plan.room.fixedFeature("baseCabinet-1") == setup.old.fixedFeature("baseCabinet-1"))
            #expect(RoomUpdateText.features(plan).contains("baseCabinet-1 kept as it is: \(why)"))
        }
    }

    @Test func anUnreadablePlanRemovesNothing() throws {
        var setup = try setUp()
        let uids = setup.reading.furnitureUIDs
        for reading in [FeatureReading.none, FeatureReading(proposals: [], wallMounted: 0, furnitureUIDs: uids)] {
            setup.reading = reading
            let plan = plan(setup)
            #expect(plan.room.fixedFeatures == setup.old.fixedFeatures)
            #expect(RoomUpdateText.wouldRemove(plan) == nil)
        }
    }

    /// The room has other furniture still, so the plan was read and the cabinet is gone from it (decision 1471).
    @Test func theLastFixedObjectGoneFromThePlanIsRemoved() throws {
        let sofa = SyntheticMagicPlanExport.FurnitureSpec.plain(
            "sofa", width: 2, depth: 0.9, height: 0.85, at: Vec2(x: 2, z: 1), uid: "mu-sofa")
        let setup = try kitchen(before: [base("mu-1", x: 2, depth: 4)], after: [sofa])
        #expect(setup.reading.proposals.isEmpty)
        let removed = plan(setup)
        #expect(removed.features == [.removed(featureID: "baseCabinet-1")])
        #expect(removed.room.fixedFeatures.isEmpty)
        // With nothing proposed, the sheet still has the box to keep it (decision 1576).
        #expect(removed.proposals.isEmpty && RoomUpdateText.hasFeatureChoices(removed))
        #expect(!RoomUpdateText.hasFeatureChoices(plan(setup, gone: .leave)))
        let kept = plan(setup, removals: ["baseCabinet-1": false])
        #expect(kept.features == [.keptThoughGone(featureID: "baseCabinet-1", namedBy: [])])
        #expect(plan(setup, gone: .leave).features == [.leftThoughGone(featureID: "baseCabinet-1")])
    }

    /// A plan with no furniture anywhere may have been exported without it.
    @Test func aPlanWithNoFurnitureAtAllRemovesNothing() throws {
        let setup = try kitchen(before: [base("mu-1", x: 2, depth: 4)], after: [])
        let plan = plan(setup)
        #expect(plan.features == [.onlyInDrawingRoom(featureID: "baseCabinet-1")])
        #expect(plan.room.fixedFeatures == setup.old.fixedFeatures)
    }

    @Test func aHandAddedFeatureStays() throws {
        var setup = try setUp()
        let index = try setup.index(UID.gone)
        setup.old.fixedFeatures[index].sourceUID = nil
        let plan = plan(setup)
        #expect(plan.features.contains(.onlyInDrawingRoom(featureID: "baseCabinet-3")))
        #expect(plan.room.fixedFeature("baseCabinet-3") != nil)
    }

    @Test func aFinishedCabinetTheOutlineDropsIsNamedWithItsFinish() throws {
        var setup = try setUp()
        var outside = setup.old.fixedFeatures[0]
        outside.id = "baseCabinet-8"
        outside.sourceUID = nil
        outside.bodyFinish = navy
        outside.footprint.center = Vec2(x: 20, z: 20)
        setup.old.fixedFeatures.append(outside)
        let plan = plan(setup)
        #expect(
            plan.dropped.contains(
                DroppedAnswer(
                    what: "baseCabinet-8, finished in Hale Navy", why: "the new outline no longer holds it")))
        #expect(!plan.features.contains { $0.featureID == "baseCabinet-8" })
    }

    // MARK: The ceiling

    @Test func aHungCabinetIsLoweredUnderTheCeilingTheOwnerKeeps() throws {
        var setup = try setUp()
        func setCeiling(_ height: Double, of room: inout Room) {
            room.ceilingHeight = height
            for index in room.walls.indices { room.walls[index].height = height }
        }
        setCeiling(2.40, of: &setup.old)
        setCeiling(2.59, of: &setup.found.room)
        propose(wallCabinet(over: setup.old.fixedFeatures[0], height: 1.067), in: &setup)
        // Added, then matched, then left where it was by a match not brought in.
        let added = plan(setup, keepOld: [.ceiling: true])
        #expect(added.issues.isEmpty, "\(added.issues)")
        let hung = try #require(added.room.fixedFeature("wallCabinet-1"))
        #expect(abs(hung.bottom - 1.333) < 1e-9 && abs(hung.height - 1.067) < 1e-9)
        setup.old.fixedFeatures.append(hung)
        let matched = plan(setup, keepOld: [.ceiling: true])
        #expect(matched.issues.isEmpty && matched.room.fixedFeature("wallCabinet-1") == hung)
        // One taller than the room is cut to it.
        let last = setup.reading.proposals.count - 1
        setup.reading.proposals[last].feature.height = 2.5
        let cut = plan(setup, keepOld: [.ceiling: true])
        #expect(cut.issues.isEmpty, "\(cut.issues)")
        #expect(cut.room.fixedFeature("wallCabinet-1").map { [$0.bottom, $0.height] } == [0, 2.40])
    }

    @Test func aHungCabinetOfTheRoomsIsLoweredUnderALowerCeiling() throws {
        var setup = try setUp()
        var hung = wallCabinet(id: "wallCabinet-1", over: setup.old.fixedFeatures[0], height: 1.0, uid: nil)
        hung.origin = .annotated
        setup.old.fixedFeatures.append(hung)
        setup.found.room.ceilingHeight = 2.2
        for index in setup.found.room.walls.indices { setup.found.room.walls[index].height = 2.2 }
        let plan = plan(setup, keepOld: [.ceiling: false])
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        #expect(abs((plan.room.fixedFeature("wallCabinet-1")?.top ?? 0) - 2.2) < 1e-9)
        #expect(plan.lowered == ["wallCabinet-1"])
        #expect(
            RoomUpdateText.features(plan).contains {
                $0.hasPrefix("wallCabinet-1 lowered to fit under the ceiling: its bottom at 3′ 11")
            })
    }

    /// A wall shelf the plan now has standing on the floor loses its elevation, and the review says so.
    @Test func aHungShelfThePlanNowStandsIsSaid() throws {
        let fixture = try CabinetUpdateHouse.make(features: [CabinetUpdateHouse.UID.kept])
        defer { fixture.remove() }
        let store = try fixture.store
        var room = try store.room()
        room.fixedFeatures[0].id = "shelving-1"
        room.fixedFeatures[0].kind = .shelving
        room.fixedFeatures[0].elevation = 1.3716
        room.fixedFeatures[0].blocksFloor = false
        room.schemaVersion = room.lowestSchemaVersion
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        let plan = try fixture.review(
            choices: RoomUpdateChoices(features: [CabinetUpdateHouse.UID.kept: true])
        ).plan
        #expect(plan.room.fixedFeature("shelving-1")?.elevation == nil)
        #expect(plan.lowered == ["shelving-1"])
        let line = "shelving-1 stands on the floor in the plan: it hung at 4′ 6″"
        #expect(RoomUpdateText.features(plan).contains(line), "\(RoomUpdateText.features(plan))")
    }

    // MARK: A wall moved in, a ceiling lowered (decision 1375, fix round 1)

    /// A made-up kitchen, 5 m by `depth`, read before and after a change in its plan: the house room holds every fixed
    /// object of the before plan.
    private func kitchen(
        before: [SyntheticMagicPlanExport.FurnitureSpec], after: [SyntheticMagicPlanExport.FurnitureSpec],
        depths: (Double, Double) = (4, 4), ceilings: (Double, Double) = (2.5, 2.5)
    ) throws -> Setup {
        func read(_ furniture: [SyntheticMagicPlanExport.FurnitureSpec], _ depth: Double, _ ceiling: Double) throws
            -> (MagicPlanImport.Found, FeatureReading)
        {
            var spec = SyntheticMagicPlanExport.RoomSpec(
                type: "Kitchen", label: "Made-up Kitchen", origin: Vec2(x: 2, z: 3),
                points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: depth), Vec2(x: 0, z: depth)],
                ceilingHeight: ceiling, furniture: furniture)
            spec.uid = "made-up-kitchen"
            let export = SyntheticMagicPlanExport(floors: [
                .init(floorType: 0, floorName: "Made-up Floor", rooms: [spec])
            ])
            let data = Data(export.planXML().utf8)
            let found = try MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
                .importPlan(planXML: data).rooms[0]
            return (found, FeatureReading.read(planXML: data, rooms: [found])[0])
        }
        let (old, oldReading) = try read(before, depths.0, ceilings.0)
        let (new, reading) = try read(after, depths.1, ceilings.1)
        return Setup(
            old: try oldReading.adding(Set(oldReading.proposals.map(\.id)), to: old.extracted.room).validated(),
            found: FoundRoom(
                name: new.extracted.room.name, floor: new.floor, proposals: new.proposals,
                ceilingSource: new.ceilingSource, unconfirmed: new.unconfirmed, issues: new.issues,
                room: new.extracted.room, log: new.extracted.log, status: .pending),
            reading: reading)
    }

    /// A base cabinet backed onto the south wall of a kitchen `depth` deep.
    private func base(_ uid: String, x: Double, depth: Double) -> SyntheticMagicPlanExport.FurnitureSpec {
        .plain(
            "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: x, z: depth - 0.3), angle: .pi, uid: uid)
    }

    /// A wall cabinet on the south wall of a kitchen 4 m deep.
    private func hung(_ uid: String, height: Double = 0.762) -> SyntheticMagicPlanExport.FurnitureSpec {
        .plain("wallcabinet", width: 0.6, depth: 0.3, height: height, at: Vec2(x: 2, z: 3.85), angle: .pi, uid: uid)
    }

    /// `plan` applied, then planned again from the same reading with the same choices: nothing is left to change.
    private func expectNothingMore(
        after plan: RoomUpdatePlan, _ setup: Setup, accepting: Set<String>? = nil,
        keepOld: [UnconfirmedValue: Bool] = [:], sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(plan.issues.isEmpty, "\(plan.issues)", sourceLocation: sourceLocation)
        var again = setup
        again.old = plan.room
        let second = self.plan(again, accepting: accepting, keepOld: keepOld)
        #expect(second.room == plan.room, sourceLocation: sourceLocation)
        #expect(second.walls.isEmpty && second.openings.isEmpty, sourceLocation: sourceLocation)
        #expect(second.lowered.isEmpty && second.dropped.isEmpty, sourceLocation: sourceLocation)
        #expect(RoomUpdateText.wouldRemove(second) == nil, sourceLocation: sourceLocation)
        #expect(
            !second.features.contains { if case .added = $0 { true } else { false } }, sourceLocation: sourceLocation)
        #expect(
            !RoomUpdateText.features(second).contains { $0.contains(" moved ") || $0.contains("slid") },
            sourceLocation: sourceLocation)
    }

    @Test(arguments: [false, true], [false, true])
    func aMatchedCabinetMovesInWithItsWall(isConfirmed: Bool, isChecked: Bool) throws {
        var setup = try kitchen(
            before: [base("mu-1", x: 2, depth: 4)], after: [base("mu-1", x: 2, depth: 3.96)], depths: (4, 3.96))
        setup.old.fixedFeatures[0].bodyFinish = navy
        setup.old.fixedFeatures[0].counterFinish = oak
        setup.old.fixedFeatures[0].height = 0.95
        setup.old.fixedFeatures[0].origin = isConfirmed ? .annotated : .inferred
        let plan = plan(setup, accepting: isChecked ? nil : [])
        #expect(plan.issues.isEmpty && plan.dropped.isEmpty, "\(plan.issues) \(plan.dropped)")
        let kept = try #require(plan.room.fixedFeature("baseCabinet-1"))
        #expect(abs(kept.footprint.center.z - 3.66) < 1e-6)
        #expect(kept.bodyFinish == navy && kept.counterFinish == oak)
        // The plan's height only for a cabinet that is brought in.
        #expect(abs(kept.height - (isChecked ? 0.9 : 0.95)) < 1e-9)
        #expect((kept.origin == .annotated) == (isConfirmed && !isChecked))
        let lines = RoomUpdateText.features(plan)
        // One the owner confirmed and keeps is slid in, wherever the plan has it (decision 1727).
        let how = isConfirmed && !isChecked ? "slid 0′ 1½″ back inside the room" : "moved 0′ 1½″ with its wall"
        #expect(lines.contains { $0.contains("baseCabinet-1") && $0.contains(how) }, "\(lines)")
        #expect(!lines.contains { $0.contains("left as it is") })
        expectNothingMore(after: plan, setup, accepting: isChecked ? nil : [])
    }

    /// A cabinet the owner moved 0.8 m along its wall, which then comes in (decision 1727): by just under 1 cm it still
    /// fits, by 4 cm it slides, and only by 20 cm does it take the plan's place.
    @Test(arguments: [0.009, 0.04, 0.20])
    func aMovedCabinetSlidesBeforeItTakesThePlansPlace(by: Double) throws {
        let depth = 4 - by
        var setup = try kitchen(
            before: [base("mu-1", x: 2, depth: 4)], after: [base("mu-1", x: 2, depth: depth)], depths: (4, depth))
        setup.old.fixedFeatures[0].origin = .annotated
        setup.old.fixedFeatures[0].footprint.center.x = 2.8
        setup.old.fixedFeatures[0].bodyFinish = navy
        let plan = plan(setup, accepting: [])
        #expect(plan.issues.isEmpty && plan.dropped.isEmpty, "\(plan.issues) \(plan.dropped)")
        let kept = try #require(plan.room.fixedFeature("baseCabinet-1"))
        #expect(kept.bodyFinish == navy && kept.origin == .annotated)
        #expect(abs(kept.footprint.center.x - (by > 0.1 ? 2 : 2.8)) < 1e-6)
        #expect(abs(kept.footprint.center.z - (by < 0.02 ? 3.7 : depth - 0.3)) < 1e-6)
        #expect(plan.slidIn.keys.sorted() == (by > 0.02 && by < 0.1 ? ["baseCabinet-1"] : []))
        #expect(plan.movedWithWall.keys.sorted() == (by > 0.1 ? ["baseCabinet-1"] : []))
    }

    @Test func aHandAddedCabinetIsSlidInWhenItsWallMovesIn() throws {
        var setup = try kitchen(
            before: [base("mu-1", x: 2, depth: 4)], after: [base("mu-2", x: 4, depth: 3.96)], depths: (4, 3.96))
        setup.old.fixedFeatures[0].sourceUID = nil
        setup.old.fixedFeatures[0].origin = .annotated
        setup.old.fixedFeatures[0].bodyFinish = navy
        let plan = plan(setup, accepting: [])
        #expect(plan.issues.isEmpty && plan.dropped.isEmpty, "\(plan.issues) \(plan.dropped)")
        let kept = try #require(plan.room.fixedFeature("baseCabinet-1"))
        #expect(abs(kept.footprint.center.z - 3.66) < 1e-6 && kept.bodyFinish == navy && kept.origin == .annotated)
        let line = "baseCabinet-1 slid 0′ 1½″ back inside the room"
        #expect(RoomUpdateText.features(plan).contains(line), "\(RoomUpdateText.features(plan))")
        #expect(RoomUpdateText.featuresWithoutBoxes(plan).contains(line))
        expectNothingMore(after: plan, setup, accepting: [])
    }

    @Test func aHandAddedCabinetFarOutsideIsDroppedAndNamed() throws {
        var setup = try kitchen(
            before: [base("mu-1", x: 2, depth: 4)], after: [base("mu-2", x: 4, depth: 3.7)], depths: (4, 3.7))
        setup.old.fixedFeatures[0].sourceUID = nil
        setup.old.fixedFeatures[0].bodyFinish = navy
        let plan = plan(setup, accepting: [])
        #expect(plan.room.fixedFeatures.isEmpty)
        #expect(plan.dropped.map(\.what) == ["baseCabinet-1, finished in Hale Navy"])
        #expect(!RoomUpdateText.features(plan).contains { $0.contains("baseCabinet-1") })
    }

    /// Whether the lower ceiling is the plan's or the owner's, and whether the cabinet was in the room or is new.
    @Test(arguments: [false, true], [false, true])
    func everyLoweringIsOnTheReview(isKept: Bool, isMatched: Bool) throws {
        let height = isKept && isMatched ? 0.5 : 0.762
        var setup = try kitchen(
            before: isMatched ? [hung("mu-w", height: height)] : [], after: [hung("mu-w")],
            ceilings: (2.5, isKept ? 2.5 : 2.0))
        if isKept {
            setup.old.ceilingHeight = 2.0
            for index in setup.old.walls.indices { setup.old.walls[index].height = 2.0 }
        }
        let keepOld: [UnconfirmedValue: Bool] = [.ceiling: isKept]
        let plan = plan(setup, keepOld: keepOld)
        #expect(plan.issues.isEmpty, "\(plan.issues)")
        let cabinet = try #require(plan.room.fixedFeature("wallCabinet-1"))
        #expect(abs(cabinet.top - 2.0) < 1e-9 && abs(cabinet.height - 0.762) < 1e-9)
        #expect(plan.lowered == ["wallCabinet-1"])
        for lines in [RoomUpdateText.features(plan), RoomUpdateText.featuresWithoutBoxes(plan)] {
            #expect(
                lines.contains("wallCabinet-1 lowered to fit under the ceiling: its bottom at 4′ ½″, 2′ 6″ tall"),
                "\(lines)")
        }
        // A new one is lowered only as it comes in, and one in the room only once.
        expectNothingMore(after: plan, setup, keepOld: keepOld)
    }

    @Test func aWallCabinetHangsAtItsUsualHeightUnderAHigherCeilingTheOwnerKeeps() throws {
        let setup = try kitchen(before: [], after: [hung("mu-w")], ceilings: (2.5, 2.0))
        let plan = plan(setup, keepOld: [.ceiling: true])
        #expect(plan.room.fixedFeature("wallCabinet-1")?.elevation == FeatureDefaults.wallCabinetElevation)
        #expect(plan.lowered.isEmpty)
    }

    // MARK: Planned again

    @Test func anAcceptedUpdatePlannedAgainChangesNothing() throws {
        let setup = try setUp()
        expectNothingMore(after: plan(setup), setup)
        expectNothingMore(after: plan(setup, accepting: []), setup, accepting: [])
    }

    @Test func aKeptRemovalStaysKept() throws {
        let setup = try setUp()
        let plan = plan(setup, removals: ["baseCabinet-3": false])
        #expect(plan.room.fixedFeature("baseCabinet-3")?.sourceUID == nil)
        expectNothingMore(after: plan, setup)
        // One a layout faces may still go once nothing faces it.
        let faced = self.plan(setup, facing: ["baseCabinet-3": ["good"]])
        #expect(faced.room.fixedFeature("baseCabinet-3")?.sourceUID == UID.gone)
        var again = setup
        again.old = faced.room
        #expect(self.plan(again).features.contains(.removed(featureID: "baseCabinet-3")))
    }

    // MARK: Over a house

    @Test func aLayoutThatCannotBeReadRemovesNothing() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        try store.addVariant(named: "good", copying: nil)
        try Data("not a layout".utf8).write(to: store.url.appending(path: "designs/good.json"))
        let review = try fixture.review()
        #expect(review.plan.room.fixedFeature("baseCabinet-3")?.sourceUID == UID.gone)
        let line = "baseCabinet-3: no longer in the plan, kept because good cannot be read and may face it"
        #expect(RoomUpdateText.features(review.plan).contains(line), "\(RoomUpdateText.features(review.plan))")
        #expect(RoomUpdateText.featuresWithoutBoxes(review.plan).contains(line))
        #expect(RoomUpdateText.removals(review.plan).isEmpty)
        // It does not stop the update.
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try store.room().fixedFeature("baseCabinet-3") != nil)
    }

    /// A layout the update leaves alone, one it kept as valid and one already invalid, edited to face a cabinet about to
    /// go.
    @Test(arguments: [false, true])
    func aLayoutThatNowFacesWhatIsRemovedRefusesTheUpdate(isInvalid: Bool) throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room())[0].layout
        // The lamp on a cabinet that stays fails a hard rule before the update.
        if isInvalid {
            layout.items[0].position = try #require(store.room().fixedFeature("baseCabinet-1")).footprint.center
        }
        try store.addVariant(named: "good", layout: layout)
        let review = try fixture.review(choices: RoomUpdateChoices(removals: ["baseCabinet-3": true]))
        let fate = try #require(review.layouts.first { $0.variant == "good" }).fate
        #expect(fate == (isInvalid ? .alreadyInvalid : .kept))
        layout.zones = [Zone(id: "view", purpose: .reading, focalPoint: .feature(id: "baseCabinet-3"))]
        try store.save(layout: layout, variant: "good")
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        #expect(try store.room().fixedFeature("baseCabinet-3") != nil)
        // The review run again keeps it.
        #expect(
            try fixture.review().plan.features.contains(.keptThoughGone(featureID: "baseCabinet-3", namedBy: ["good"])))
    }

    /// A layout the review read and the update leaves alone, unreadable by the time it is applied: what it may face
    /// cannot be known.
    @Test func aLayoutNoLongerReadableRefusesTheUpdate() throws {
        let fixture = try CabinetUpdateHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        let layout = SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room())[0].layout
        try store.addVariant(named: "good", layout: layout)
        let review = try fixture.review(choices: RoomUpdateChoices(removals: ["baseCabinet-3": true]))
        #expect(review.unread.isEmpty && review.plan.room.fixedFeature("baseCabinet-3") == nil)
        let file = store.url.appending(path: "designs/good.json")
        let stored = try Data(contentsOf: file)
        try Data("not a layout".utf8).write(to: file)
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        #expect(try store.room().fixedFeature("baseCabinet-3") != nil)
        try stored.write(to: file)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try store.room().fixedFeature("baseCabinet-3") == nil)
    }

    /// The same for a feature the plan never had, which the new outline drops: a layout that faces it only now.
    @Test func aLayoutThatNowFacesWhatTheOutlineDropsRefusesTheUpdate() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        for (name, depth) in [("before", 4.0), ("after", 3.0)] {
            let export = SyntheticMagicPlanExport(floors: [
                .init(
                    floorType: 0, floorName: "Made-up Floor",
                    rooms: [
                        .init(
                            type: "Kitchen", label: "Made-up Kitchen", origin: .zero,
                            points: [.zero, Vec2(x: 5, z: 0), Vec2(x: 5, z: depth), Vec2(x: 0, z: depth)],
                            ceilingHeight: 2.5, uid: "made-up-kitchen")
                    ])
            ])
            try export.write(to: directory.appending(path: name))
        }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let before = try library.create(from: directory.appending(path: "before"), at: UpdateTestHouse.beforeDate)
        let slug = try library.add(
            0, of: before.id, name: "Made-up Kitchen", ceilingHeight: 2.5, roomType: .other
        ).slug
        let store = try house.store(forRoom: slug)
        var room = try store.room()
        room.fixedFeatures = [
            FixedFeature(
                id: "fireplace-1", kind: .fireplace,
                footprint: OrientedBox(center: Vec2(x: 2, z: 3.7), width: 1, depth: 0.6, yawDegrees: 180),
                height: 1.2, blocksFloor: true)
        ]
        try ContractCoding.encoder.encode(try room.validated()).write(to: store.url.appending(path: "room.json"))
        try store.addVariant(named: "good", copying: nil)
        let after = try library.create(from: directory.appending(path: "after"), at: UpdateTestHouse.afterDate)
        let review = try RoomUpdater.review(
            record: after, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house)
        #expect(review.plan.dropped.map(\.what) == ["fireplace-1"] && review.plan.room.fixedFeatures.isEmpty)
        var layout = try store.layout(variant: "good")
        layout.zones = [Zone(id: "view", purpose: .reading, focalPoint: .feature(id: "fireplace-1"))]
        try store.save(layout: layout, variant: "good")
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: house) }
        #expect(try store.room().fixedFeature("fireplace-1") != nil)
    }

    @Test func anUpdateOfAHouseRoomRemovesAndKeepsWhatALayoutFaces() throws {
        for isFaced in [false, true] {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let pair = try SyntheticMagicPlanUpdate.pair(
                of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
            try pair.before.write(to: directory.appending(path: "before"))
            try pair.after.write(to: directory.appending(path: "after"))
            let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
            let library = ImportLibrary(house: house)
            let before = try library.create(
                from: directory.appending(path: "before"), at: UpdateTestHouse.beforeDate)
            let slug = try library.add(
                0, of: before.id, name: "Made-up Living", ceilingHeight: before.rooms[0].room.ceilingHeight,
                roomType: .livingRoom, features: [UID.kept, UID.moved, UID.gone]
            ).slug
            let store = try house.store(forRoom: slug)
            var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room())[0].layout
            if isFaced {
                layout.zones = [Zone(id: "view", purpose: .reading, focalPoint: .feature(id: "baseCabinet-3"))]
            }
            try store.addVariant(named: "good", layout: layout)
            let after = try library.create(from: directory.appending(path: "after"), at: UpdateTestHouse.afterDate)
            let review = try RoomUpdater.review(
                record: after, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house,
                choices: RoomUpdateChoices(removals: ["baseCabinet-3": true]))
            #expect(
                review.plan.features.contains(
                    isFaced
                        ? .keptThoughGone(featureID: "baseCabinet-3", namedBy: ["good"])
                        : .removed(featureID: "baseCabinet-3")))
            _ = try RoomUpdater.apply(review, house: house)
            #expect(
                try store.room().fixedFeatures.map(\.id)
                    == ["baseCabinet-1", "baseCabinet-2"] + (isFaced ? ["baseCabinet-3"] : []))
            #expect(RoomUpdater.usedIDs(store).contains("baseCabinet-3"))
        }
    }
}
