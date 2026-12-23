import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A room's floor in an update from a newer plan (decision 1388), over made-up plans and a made-up house.
struct FloorUpdateTests {
    private static let hardwood = MagicPlanFloorTypes.finish(for: "Hardwood")
    private static let decking = MagicPlanFloorTypes.finish(for: "Decking")
    private static let tile = MagicPlanFloorTypes.finish(for: "Tile")
    private static let cork = MagicPlanFloorTypes.finish(for: "Made-up Cork")
    private static let slate = SurfaceFinish(kind: .tile, name: "Made-up Slate", source: .lab)
    private static let oak = SurfaceFinish(
        kind: .wood, color: LabColor(l: 45, a: 9, b: 20), name: "White oak", source: .lab)
    private static let paint = SurfaceFinish(kind: .paint, name: "Made-up White", source: .lab)

    private func settle(
        _ old: SurfaceFinish?, _ new: SurfaceFinish?, was: SurfaceFinish? = nil, keepOld: Bool? = nil
    ) -> FloorUpdate.Settled {
        FloorUpdate.settle(old: old, new: new, was: was, keepOld: keepOld)
    }

    private func kept(_ floor: SurfaceFinish?) -> FloorUpdate.Settled { .init(floor: floor) }

    private func taken(_ floor: SurfaceFinish, from old: SurfaceFinish?) -> FloorUpdate.Settled {
        .init(floor: floor, change: FloorChange(old: old, new: floor))
    }

    // MARK: The rules, one test a row

    @Test func aPlanWithNoFloorTypeTakesNoFloorAway() {
        for floor in [nil, Self.hardwood, Self.slate] {
            for was in [nil, Self.hardwood, Self.tile] {
                #expect(settle(floor, nil, was: was) == kept(floor))
                #expect(settle(floor, nil, was: was, keepOld: false) == kept(floor))
            }
        }
    }

    @Test func aFloorTheOwnerClearedStaysUnset() {
        #expect(settle(nil, Self.hardwood, was: Self.hardwood) == kept(nil))
        #expect(settle(nil, Self.cork, was: MagicPlanFloorTypes.finish(for: "made-up cork")) == kept(nil))
    }

    @Test func anUnsetFloorTakesWhatMagicPlanSaysNew() {
        #expect(settle(nil, Self.hardwood, was: Self.tile) == taken(Self.hardwood, from: nil))
        // An import from before floor types were read says nothing of one.
        #expect(settle(nil, Self.hardwood) == taken(Self.hardwood, from: nil))
    }

    @Test func aFloorStillMagicPlansFollowsThePlan() {
        for was in [nil, Self.hardwood, Self.tile] {
            #expect(settle(Self.hardwood, Self.hardwood, was: was) == kept(Self.hardwood))
            #expect(settle(Self.tile, Self.hardwood, was: was) == taken(Self.hardwood, from: Self.tile))
            // Another word of the same kind is another floor.
            #expect(settle(Self.decking, Self.hardwood, was: was) == taken(Self.hardwood, from: Self.decking))
        }
        let lowercased = MagicPlanFloorTypes.finish(for: "hardwood")
        #expect(settle(lowercased, Self.hardwood) == kept(lowercased))
    }

    @Test func anOwnersFloorOfTheSameKindStaysQuietly() {
        for was in [nil, Self.tile, Self.hardwood] {
            #expect(settle(Self.oak, Self.hardwood, was: was, keepOld: false) == kept(Self.oak))
        }
        // `other` is every kind MagicPlan's owner names, so its name counts too.
        let owners = SurfaceFinish(kind: .other, name: "made-up CORK", source: .lab)
        #expect(settle(owners, Self.cork) == kept(owners))
        for name in [nil, "Made-up Felt"] {
            let another = SurfaceFinish(kind: .other, name: name, source: .lab)
            #expect(settle(another, Self.cork).conflict != nil)
        }
    }

    @Test func anOwnersFloorStaysQuietlyWhenMagicPlanSaidNothingNew() {
        #expect(settle(Self.slate, Self.hardwood, was: Self.hardwood) == kept(Self.slate))
        #expect(settle(Self.slate, Self.hardwood, was: Self.hardwood, keepOld: false) == kept(Self.slate))
    }

    @Test func anotherFloorInMagicPlanIsAConflictTheOwnersStandsIn() {
        for was in [nil, Self.tile, Self.decking] {
            let conflict = FloorConflict(old: Self.slate, new: Self.hardwood, keepsOld: true)
            #expect(settle(Self.slate, Self.hardwood, was: was) == .init(floor: Self.slate, conflict: conflict))
            #expect(settle(Self.slate, Self.hardwood, was: was, keepOld: true) == settle(Self.slate, Self.hardwood))
            var other = conflict
            other.keepsOld = false
            #expect(
                settle(Self.slate, Self.hardwood, was: was, keepOld: false)
                    == .init(
                        floor: Self.hardwood, change: FloorChange(old: Self.slate, new: Self.hardwood), conflict: other)
            )
        }
    }

    // MARK: Words

    @Test func theFloorsWords() {
        #expect(
            RoomUpdateText.floorChange(FloorChange(old: nil, new: Self.hardwood))
                == "floor: wood, from MagicPlan's 'Hardwood' (it was not set)")
        #expect(
            RoomUpdateText.floorChange(FloorChange(old: Self.tile, new: Self.hardwood))
                == "floor: from tile, MagicPlan's 'Tile', to wood, MagicPlan's 'Hardwood'")
        #expect(
            RoomUpdateText.floorChange(FloorChange(old: Self.cork, new: Self.tile))
                == "floor: from other, MagicPlan's 'Made-up Cork', to tile, MagicPlan's 'Tile'")
        let floors = RoomUpdateText.floors(of: FloorConflict(old: Self.slate, new: Self.hardwood, keepsOld: true))
        #expect(floors.magicPlans == "MagicPlan's wood ('Hardwood')")
        #expect(floors.yours == "Yours: tile, Made-up Slate")
    }

    /// The owner reads that their floor has a color or an image before choosing MagicPlan's, which has neither. No color
    /// is named.
    @Test func whatTheOwnersFloorHasIsSaid() {
        let color = LabColor(l: 45, a: 9, b: 20)
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png)
        let cases: [(SurfaceFinish, String)] = [
            (SurfaceFinish(kind: .wood, source: .lab), "Yours: wood"),
            (SurfaceFinish(kind: .wood, color: color, source: .lab), "Yours: wood, with your color"),
            (SurfaceFinish(kind: .wood, source: .image, image: image), "Yours: wood, with an image"),
            (
                SurfaceFinish(kind: .tile, color: color, name: "Made-up Slate", source: .lab),
                "Yours: tile, Made-up Slate, with your color"
            ),
            (
                SurfaceFinish(kind: .tile, color: color, name: "Made-up Slate", source: .lab, image: image),
                "Yours: tile, Made-up Slate, with your color and an image"
            ),
        ]
        for (floor, words) in cases {
            let conflict = FloorConflict(old: floor, new: Self.hardwood, keepsOld: true)
            #expect(RoomUpdateText.floors(of: conflict).yours == words)
            #expect(RoomUpdateText.floors(of: conflict).magicPlans == "MagicPlan's wood ('Hardwood')")
        }
    }

    // MARK: The house, from records

    private func review(
        _ fixture: UpdateTestHouse, of record: ImportRecord? = nil, choices: RoomUpdateChoices = .defaults
    ) throws -> RoomUpdateReview {
        try RoomUpdater.review(
            record: record ?? fixture.afterRecord,
            match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID), house: fixture.house,
            choices: choices)
    }

    private func finishes(_ review: RoomUpdateReview) throws -> [String] {
        try #require(RoomUpdateText.sections(review).first { $0.label == "Finishes" }).parts
    }

    private func answer(_ surfaces: RoomSurfaces?, in fixture: UpdateTestHouse) throws {
        let store = try fixture.store
        let room = try store.room()
        try store.replaceRoom(
            with: try room.answering(.surfaces(surfaces)), expecting: room,
            recording: HistoryEntry(
                timestamp: UpdateTestHouse.afterDate, variant: "main", roomAnswer: .surfaces(surfaces), actor: .user))
    }

    private func again(_ fixture: UpdateTestHouse, folder: String = "after", days: Double = 1) throws -> ImportRecord {
        try fixture.library.create(
            from: fixture.directory.appending(path: folder),
            at: UpdateTestHouse.afterDate.addingTimeInterval(days * 86_400))
    }

    @Test func magicPlansFloorFollowsTheNewerPlan() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        #expect(try fixture.store.room().surfaces == RoomSurfaces(floor: Self.tile))
        let review = try review(fixture)
        #expect(try finishes(review) == ["floor: from tile, MagicPlan's 'Tile', to wood, MagicPlan's 'Hardwood'"])
        #expect(review.plan.finishesCarried.isEmpty && review.plan.floorConflict == nil)
        try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.room().surfaces == RoomSurfaces(floor: Self.hardwood))
        let next = try self.review(fixture, of: try again(fixture))
        #expect(try finishes(next) == ["carried: floor"] && next.plan.floorChange == nil)
    }

    @Test(arguments: [true, false]) func aRoomWithOnlyWallsOrNothingTakesTheFloor(hasWalls: Bool) throws {
        let fixture = try UpdateTestHouse.make(layouts: false, floorTypes: (nil, "Hardwood"))
        defer { fixture.remove() }
        #expect(try fixture.store.room().surfaces == nil)
        let walls = hasWalls ? Self.paint : nil
        if hasWalls { try answer(RoomSurfaces(walls: walls), in: fixture) }
        let review = try review(fixture)
        #expect(
            try finishes(review) == ["floor: wood, from MagicPlan's 'Hardwood' (it was not set)"]
                + (hasWalls ? ["carried: walls"] : []))
        try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.room().surfaces == RoomSurfaces(floor: Self.hardwood, walls: walls))
    }

    @Test func aClearedFloorStaysClearedUntilMagicPlanChangesIt() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try answer(nil, in: fixture)
        let same = try review(fixture, of: try again(fixture, folder: "before"))
        #expect(same.plan.room.surfaces == nil)
        #expect(try finishes(same) == ["none"])
        let changed = try review(fixture)
        #expect(changed.plan.room.surfaces == RoomSurfaces(floor: Self.hardwood))
        #expect(changed.plan.floorChange == FloorChange(old: nil, new: Self.hardwood))
    }

    @Test func anUpdateOfTheFloorAloneIsWritten() throws {
        let fixture = try UpdateTestHouse.make(layouts: false, importAfter: false)
        defer { fixture.remove() }
        var export = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated()).before
        export.floors[0].rooms[0].floorType = "Hardwood"
        try export.write(to: fixture.directory.appending(path: "floor-only"))
        let review = try review(fixture, of: try again(fixture, folder: "floor-only"))
        var expected = review.plan.before
        expected.surfaces = RoomSurfaces(floor: Self.hardwood)
        // The newer import's date.
        expected.provenance = review.plan.room.provenance
        #expect(review.plan.room == expected && review.plan.walls.isEmpty && review.plan.openings.isEmpty)
        #expect(review.canApply)
        let outcome = try RoomUpdater.apply(review, house: fixture.house)
        #expect(outcome.warnings.isEmpty)
        #expect(try fixture.store.room() == expected)
        #expect(try fixture.store.history().last?.roomUpdate != nil)
    }

    /// Kept or replaced, the owner is not asked again by the same plan.
    @Test(arguments: [true, false]) func aSettledFloorIsNotAskedAboutAgain(keepsOwners: Bool) throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try answer(RoomSurfaces(floor: Self.slate, walls: Self.paint), in: fixture)
        let byDefault = try review(fixture)
        #expect(
            byDefault.plan.floorConflict == FloorConflict(old: Self.slate, new: Self.hardwood, keepsOld: true))
        #expect(
            try finishes(byDefault) == [
                "floor: yours tile, Made-up Slate; MagicPlan's wood ('Hardwood') (yours kept)",
                "carried: floor and walls",
            ])
        let review =
            keepsOwners ? byDefault : try review(fixture, choices: RoomUpdateChoices(keepOldFloor: false))
        if !keepsOwners {
            #expect(
                try finishes(review) == [
                    "floor: yours tile, Made-up Slate; MagicPlan's wood ('Hardwood') (MagicPlan's kept)",
                    "carried: walls",
                ])
        }
        try RoomUpdater.apply(review, house: fixture.house)
        let floor = keepsOwners ? Self.slate : Self.hardwood
        #expect(try fixture.store.room().surfaces == RoomSurfaces(floor: floor, walls: Self.paint))

        let next = try self.review(fixture, of: try again(fixture))
        #expect(next.plan.floorConflict == nil && next.plan.floorChange == nil)
        #expect(next.plan.room.surfaces == RoomSurfaces(floor: floor, walls: Self.paint))
        #expect(try finishes(next) == ["carried: floor and walls"])
    }

    /// A plan with no floor type between two that say Hardwood does not make Hardwood new: a floor the owner cleared
    /// stays unset, and one they kept is not asked about again.
    @Test(arguments: [true, false]) func aPlanWithoutAFloorTypeIsLookedPast(isCleared: Bool) throws {
        let fixture = try UpdateTestHouse.make(layouts: false, floorTypes: ("Hardwood", nil))
        defer { fixture.remove() }
        let owners = isCleared ? nil : RoomSurfaces(floor: Self.slate)
        try answer(owners, in: fixture)
        try RoomUpdater.apply(try review(fixture), house: fixture.house)
        #expect(try fixture.store.room().surfaces == owners)

        let next = try review(fixture, of: try again(fixture, folder: "before"))
        #expect(next.plan.room.surfaces == owners)
        #expect(next.plan.floorChange == nil && next.plan.floorConflict == nil)
        #expect(try finishes(next) == [isCleared ? "none" : "carried: floor"])
        // The numbers are still compared with the newest import alone.
        let previous = RoomUpdater.previousImport(of: fixture.slug, excluding: "none", library: fixture.library)
        #expect(previous?.room == fixture.afterRecord.rooms[0].room)
    }

    /// A room with closets and coverings takes a floor and nothing else.
    @Test func aRoomWithClosetsAndCoveringsTakesOnlyTheFloor() throws {
        var before = ClosetSamples.hallPlan()
        before.floors[0].rooms[0].items.append(
            .init(
                element: .window, symbolID: "windowfixed", wallIndex: 2, u: 0.5, width: 1, height: 1.2, sill: 0.9,
                uid: "made-up-window"))
        var after = before
        after.floors[0].rooms[0].floorType = "Hardwood"
        let fixture = try ClosetUpdateHouse.make(before: before, after: after)
        defer { fixture.remove() }
        let window = try #require(try fixture.store.room().openings.first { $0.kind == .window })
        let shade = OpeningCovering(openingID: window.id, covering: WindowCovering(type: .roller, source: .hex))
        try fixture.answer(.coverings([shade]))
        let old = try fixture.store.room()
        #expect(old.closets?.count == 1 && old.surfaces == nil)

        let review = try fixture.review()
        #expect(review.plan.issues.isEmpty && review.canApply)
        try RoomUpdater.apply(review, house: fixture.house)
        let room = try fixture.store.room()
        #expect(room.surfaces == RoomSurfaces(floor: Self.hardwood))
        #expect(room.schemaVersion == 10 && room.schemaVersion == room.lowestSchemaVersion)
        #expect(try room.validated() == room)
        var expected = old
        expected.surfaces = room.surfaces
        // The newer import's date.
        expected.provenance = room.provenance
        #expect(room == expected)
    }

    /// Find Built-Ins in Its Plan… reads the plan the floor came from, and leaves the floor alone.
    @Test func findingBuiltInsLeavesTheFloor() throws {
        let fixture = try UpdateTestHouse.make(layouts: false, importAfter: false)
        defer { fixture.remove() }
        for surfaces in [nil, RoomSurfaces(floor: Self.slate)] {
            try answer(surfaces, in: fixture)
            let review = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
            #expect(review.plan.room.surfaces == surfaces)
            #expect(review.plan.floorChange == nil && review.plan.floorConflict == nil)
        }
    }

    /// What a layout proposes for the floor is the layout's, whatever the room's floor becomes.
    @Test func aLayoutsProposedFloorIsLeft() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        var layout = try store.layout(variant: "good")
        layout.proposedSurfaces = RoomSurfaces(floor: Self.oak)
        try store.addVariant(named: "oak-floor", layout: layout)
        let review = try review(fixture)
        #expect(review.plan.floorChange != nil)
        try RoomUpdater.apply(review, house: fixture.house)
        for name in try store.manifest().variants.map(\.name) where name.hasPrefix("oak-floor") {
            #expect(try store.layout(variant: name).proposedSurfaces == RoomSurfaces(floor: Self.oak))
        }
    }
}
