import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The built-in sheet's fields (decisions 1730 to 1732) over `dining-cabinets`, 5.2 by 4.2 m and 2.6 m high: a run along
/// `wall-1`, which starts at the origin and runs down the page, and an island on no wall.
struct BuiltInFormTests {
    private let room: Room
    private let oak = SurfaceFinish(kind: .wood, name: "Made-up Oak", source: .lab)

    init() throws {
        room = try fixtureCatalog.room("dining-cabinets")
    }

    private func form(_ id: String, _ edit: (inout BuiltInForm) -> Void = { _ in }) throws -> BuiltInForm {
        var form = BuiltInForm.changing(try #require(room.fixedFeature(id)), in: room)
        edit(&form)
        return form
    }

    private func feature(_ id: String, _ edit: (inout BuiltInForm) -> Void) throws -> FixedFeature {
        let form = try form(id, edit)
        #expect(form.problem(in: room) == nil)
        return try #require(form.feature(in: room))
    }

    private func isNear(_ box: OrientedBox, x: Double, z: Double) -> Bool {
        abs(box.center.x - x) < 1e-6 && abs(box.center.z - z) < 1e-6
    }

    // MARK: One, on a wall

    /// One of each kind has an article that reads as English, "another" for a fixed object of no named kind.
    @Test func aKindReadsWithItsArticle() {
        #expect(FeatureProposalGroups.aWords(for: .other) == "another fixed object")
        #expect(FeatureProposalGroups.aWords(for: .island) == "an island")
        #expect(FeatureProposalGroups.aWords(for: .baseCabinet) == "a base cabinet")
        #expect(FeatureProposalGroups.aWords(for: .shelving) == "built-in shelving")
    }

    @Test func aHeightAloneKeepsThePlaceAndTheFinish() throws {
        let stored = try #require(room.fixedFeature("baseCabinet-2"))
        let changed = try feature("baseCabinet-2") { $0.height.text = "3′ 0½″" }
        #expect(changed.footprint == stored.footprint && changed.bodyFinish == stored.bodyFinish)
        #expect(abs(changed.height - 36.5 * 0.0254) < 1e-9 && changed.elevation == nil)
    }

    @Test func anUntouchedFormDescribesWhatIsStored() throws {
        for feature in room.fixedFeatures {
            let form = try form(feature.id)
            #expect(form.feature(in: room) == feature && form.problem(in: room) == nil)
            #expect((form.wallID == nil) == (feature.kind == .island))
        }
    }

    /// The right end of `wall-1`, seen from inside, is at the origin, and a wider cabinet grows away from it.
    @Test func thePlaceIsMeasuredFromTheWallsRightEnd() throws {
        let moved = try feature("baseCabinet-2") {
            guard case .wall(let id, var offset) = $0.place else { return }
            offset.text = "1′ 0″"
            $0.place = .wall(wallID: id, offset: offset)
        }
        #expect(isNear(moved.footprint, x: 0.305, z: 0.3048 + 0.3))
        let wider = try feature("baseCabinet-2") { $0.width.text = "2′ 0″" }
        #expect(isNear(wider.footprint, x: 0.305, z: 0.6 + 0.3048))
        let deeper = try feature("baseCabinet-2") { $0.depth.text = "2′ 6″" }
        #expect(isNear(deeper.footprint, x: 0.381, z: 0.9))
    }

    @Test func anotherWallTakesItAcrossAndTheFirstGivesItsPlaceBack() throws {
        let across = try feature("baseCabinet-2") { $0.setWall("wall-3", in: room) }
        #expect(isNear(across.footprint, x: 5.2 - 0.305, z: 0.9))
        #expect(abs(across.footprint.yawDegrees - 270) < 1e-6)
        let back = try form("baseCabinet-2") {
            $0.setWall("wall-3", in: room)
            $0.setWall("wall-1", in: room)
        }
        #expect(back == (try form("baseCabinet-2")))
        // Off the wall it stands where it did, as far from two walls as it was.
        let free = try feature("baseCabinet-2") { $0.setWall(nil, in: room) }
        #expect(isNear(free.footprint, x: 0.305, z: 0.9))
    }

    // MARK: One, on no wall

    @Test func anIslandIsPlacedFromTwoWallsAndTurned() throws {
        let island = try form("island-1")
        guard case .free(let sides) = island.place else {
            Issue.record("the island is on a wall")
            return
        }
        #expect(sides.map(\.wallID) == ["wall-4", "wall-1"])
        #expect(abs(sides[0].distance.original - 0.75) < 1e-9 && abs(sides[1].distance.original - 1.68) < 1e-9)
        let moved = try feature("island-1") {
            var sides = sides
            sides[0].distance.text = "3′ 0″"
            $0.place = .free(sides)
        }
        #expect(isNear(moved.footprint, x: 2.13, z: 0.9144 + 0.75))
        // Its near sides stay as far from the walls.
        let turned = try feature("island-1") { $0.turnQuarter() }
        #expect(isNear(turned.footprint, x: 1.68 + 0.75, z: 0.75 + 0.45))
        #expect(turned.footprint.yawDegrees == 0)
    }

    // MARK: Kinds

    @Test func aKindWithNoTopDropsTheTopsFinishAndSaysSo() throws {
        var room = room
        room.fixedFeatures[0].counterFinish = oak
        var form = BuiltInForm.changing(room.fixedFeatures[0], in: room)
        #expect(BuiltInDraft.one(form).notes(in: room).isEmpty)
        form.setKind(.wallCabinet, in: room)
        let changed = try #require(form.feature(in: room))
        #expect(changed.kind == .wallCabinet && !changed.blocksFloor && changed.counterFinish == nil)
        #expect(changed.height == room.fixedFeatures[0].height)
        #expect(
            BuiltInDraft.one(form).notes(in: room).contains(
                "A wall cabinet has no top to finish, so the top's Made-up Oak goes when you save."))
    }

    @Test(arguments: ["dining-cabinets", "living-rect"])
    func aNewOneOfEachKindStartsWhereItFits(slug: String) throws {
        let room = try fixtureCatalog.room(slug)
        for kind in BuiltInForm.adding(to: room).kinds {
            let form = BuiltInForm.adding(kind, to: room)
            #expect(form.kind == kind && form.problem(in: room) == nil, "\(kind)")
            let feature = try #require(form.feature(in: room))
            #expect(feature.blocksFloor == kind.defaultBlocksFloor)
            guard kind != .island && kind != .column else { continue }
            #expect(BuiltInDraft.one(form).notes(in: room).isEmpty, "\(kind)")
        }
    }

    @Test func aNewOnesKindSetsTheLengthsNotTyped() {
        var form = BuiltInForm.adding(to: room)
        form.width.text = "2′ 6″"
        form.setKind(.wallCabinet, in: room)
        #expect(form.width.text == "2′ 6″" && form.bottom.text == "4′ 6″" && form.height.text == "2′ 6″")
        #expect(!form.blocksFloor)
        #expect(!form.kinds.contains(.closet) && !form.kinds.contains(.vent))
    }

    // MARK: Why not

    @Test func eachProblemIsSaidInFeetAndInches() throws {
        let cases: [((inout BuiltInForm) -> Void, String)] = [
            ({ $0.width.text = "wide" }, "Enter the width as a length, such as 2′ 0″."),
            ({ $0.depth.text = "0″" }, "Enter the depth as a length, such as 2′ 0″."),
            (
                { $0.height.text = "9′ 0″" },
                "baseCabinet-2 would reach above the ceiling, which is 8′ 6½″ high."
            ),
            (
                { $0.place = .wall(wallID: "wall-1", offset: LengthEntry(4)) },
                "baseCabinet-2 doesn't fit there on wall-1, which is 13′ 9½″ long."
            ),
            (
                { $0.place = .wall(wallID: "wall-9", offset: LengthEntry(0)) },
                "The wall it stands on is no longer in this room. Choose another."
            ),
        ]
        for (edit, words) in cases {
            let form = try form("baseCabinet-2", edit)
            #expect(form.problem(in: room) == words)
            #expect(form.answer(in: room) == nil)
        }
        let island = try form("island-1") {
            guard case .free(var sides) = $0.place else { return }
            sides[1].distance = LengthEntry(4.5)
            $0.place = .free(sides)
        }
        #expect(island.problem(in: room) == "island-1 would reach outside the room.")
    }

    /// Validation lets a feature with no elevation from before cabinetry stand above the ceiling (decision 1362), and it
    /// can still be moved.
    @Test func aStoredHeightAboveTheCeilingDoesNotHoldAMove() throws {
        var low = room
        low.fixedFeatures.removeAll { $0.elevation != nil }
        low.ceilingHeight = 2.11
        var form = BuiltInForm.changing(try #require(low.fixedFeature("tallCabinet-1")), in: low)
        form.width.text = "1′ 6″"
        #expect(form.problem(in: low) == nil)
        form.height.text = "7′ 1″"
        #expect(form.problem(in: low)?.contains("above the ceiling") == true)
    }

    // MARK: Several

    @Test func aRowOffersEachCabinetThenItsKindThenTheRun() {
        let row = (1...4).map { "baseCabinet-\($0)" }
        let choices = BuiltInChoice.choices(for: row, in: room)
        #expect(choices.map(\.featureIDs.count) == [1, 1, 1, 1, 4, 8])
        #expect(choices[1].label == "Only baseCabinet-2 (1′ 11½″ wide)")
        #expect(choices[4].label == "The base cabinets of this run (4)")
        #expect(BuiltInChoice.choices(for: ["island-1"], in: room).map(\.label) == ["island-1"])
    }

    @Test func severalTakeWhatIsTypedAndKeepTheirOwnOfTheRest() throws {
        let run = try #require(CabinetRuns.run(of: "baseCabinet-1", in: room)).memberIDs
        guard case .several(var form)? = BuiltInDraft(run, in: room) else {
            Issue.record("not several")
            return
        }
        #expect(form.wallID == "wall-1" && form.depth.text.isEmpty && form.height.original == nil)
        #expect(BuiltInDraft.several(form).answer(in: room) != nil)
        form.move.text = "6″"
        let draft = BuiltInDraft.several(form)
        #expect(draft.problem(in: room) == nil && draft.notes(in: room).isEmpty)
        guard case .setFixedFeatures(let moved, _)? = draft.answer(in: room) else {
            Issue.record("no answer")
            return
        }
        #expect(moved.count == 8)
        for feature in moved {
            let stored = try #require(room.fixedFeature(feature.id))
            #expect(isNear(feature.footprint, x: stored.footprint.center.x, z: stored.footprint.center.z + 0.1524))
            #expect(feature.height == stored.height && feature.footprint.depth == stored.footprint.depth)
        }
        // To the right, the first would go through the corner.
        form.movesLeft = false
        #expect(
            BuiltInDraft.several(form).problem(in: room)?.hasSuffix("would reach outside the room.") == true)
    }

    @Test func aSharedHeightReachesEachAndANeighborIsNamed() throws {
        guard case .several(var form)? = BuiltInDraft((1...4).map { "baseCabinet-\($0)" }, in: room) else {
            Issue.record("not several")
            return
        }
        #expect(form.height.text == "3′ 0″")
        form.height.text = "3′ 1″"
        #expect(BuiltInDraft.several(form).features(in: room)?.allSatisfy { abs($0.height - 0.9398) < 1e-9 } == true)
        form.height.text = ""
        #expect(BuiltInDraft.several(form).problem(in: room) == "Enter the height as a length, such as 2′ 0″.")
        form.height.text = "3′ 0″"
        form.move.text = "6″"
        #expect(BuiltInDraft.several(form).notes(in: room) == ["This overlaps tallCabinet-1."])
    }

    // MARK: The layouts

    @Test func aLayoutThatWouldFailIsNamedAndOneThatDoesNotIsNot() throws {
        let good = BuiltInChanges.NamedLayout(
            name: "good", layout: try fixtureCatalog.layout(room: "dining-cabinets", variant: "good"))
        let island = try #require(BuiltInForm.adding(.island, to: room).answer(in: room))
        #expect(BuiltInChanges.newlyFailing(island, in: room, layouts: [good]) == ["good"])
        let taller = try #require(try form("baseCabinet-2") { $0.height.text = "3′ 1″" }.answer(in: room))
        #expect(BuiltInChanges.newlyFailing(taller, in: room, layouts: [good]).isEmpty)
        #expect(BuiltInText.fails([]) == nil)
        #expect(
            BuiltInText.fails(["good"])
                == "The layout “good” would then fail a hard rule. Nothing in it is moved. Open it and use Repair.")
    }

    @Test func removingAllSaysWhatStays() {
        #expect(BuiltInText.removeAllButton(1) == "Remove 1 Built-In")
        #expect(BuiltInText.removeAllButton(12) == "Remove 12 Built-Ins")
        #expect(BuiltInText.keeps([], facedBy: ["good"]) == nil)
        #expect(
            BuiltInText.keeps(["fireplace-1"], facedBy: ["good"])
                == "fireplace-1 stays: the layout “good” has its focal point there.")
        #expect(
            BuiltInText.keeps(["fireplace-1", "island-1"], facedBy: ["good", "cozy"])
                == "fireplace-1 and island-1 stay: the layouts “good” and “cozy” have their focal point there.")
    }

    @Test func removingSaysWhatGoes() throws {
        var features = room.fixedFeatures.filter { $0.kind == .baseCabinet }
        #expect(
            BuiltInText.removeNote([features[0]], layoutCount: 1)
                == "It goes from the room's layout, with its finish, Made-up Navy. Undo brings it back.")
        #expect(
            BuiltInText.removeNote([features[0]], layoutCount: 2)
                == "It goes from both of the room's layouts, with its finish, Made-up Navy. Undo brings it back.")
        features[1].sourceUID = "made-up-uid"
        #expect(
            BuiltInText.removeNote(features, layoutCount: 3)
                == "They go from all 3 of the room's layouts, with their finish, Made-up Navy. Undo brings them back. "
                + "After you quit, Find Built-Ins in Its Plan… can bring back what came from MagicPlan, without its finish."
        )
        var room = room
        room.fixedFeatures[1].sourceUID = "made-up-uid"
        #expect(
            BuiltInChanges.removal(of: ["baseCabinet-1", "baseCabinet-2"], in: room)
                == .removeFixedFeatures(
                    featureIDs: ["baseCabinet-1", "baseCabinet-2"], sourceUIDs: ["baseCabinet-2": "made-up-uid"]))
    }
}
