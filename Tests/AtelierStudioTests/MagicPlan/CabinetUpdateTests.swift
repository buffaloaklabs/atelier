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
        removals: [String: Bool] = [:], facing: [String: [String]] = [:]
    ) -> RoomUpdatePlan {
        let features = setup.reading.proposals.map { ($0.id, accepting?.contains($0.id) ?? true) }
        return RoomUpdatePlan.make(
            old: setup.old, oldUnconfirmed: [], found: setup.found, reading: setup.reading,
            match: RoomUpdateMatch(foundIndex: 0, slug: setup.old.id, how: .sourceUID), facing: facing,
            choices: RoomUpdateChoices(
                keepOld: keepOld, features: Dictionary(uniqueKeysWithValues: features), removals: removals))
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
        let plan = plan(try setUp(), accepting: [])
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
        // Whether or not the plan's own cabinets are brought in.
        for accepting in [nil, Set<String>()] {
            let plan = plan(setup, accepting: accepting)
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

    @Test func anUncheckedRemovalKeepsIt() throws {
        let setup = try setUp()
        let plan = plan(setup, removals: ["baseCabinet-3": false])
        #expect(plan.features.contains(.keptThoughGone(featureID: "baseCabinet-3", namedBy: [])))
        #expect(plan.room.fixedFeature("baseCabinet-3") == setup.old.fixedFeature("baseCabinet-3"))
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

    // MARK: Over a house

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
                record: after, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house)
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
