import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A closet's built-ins in the built-in sheet's fields, the inspector's rows and the finish scopes (decision 1814), over
/// `bedroom-closet-shelves`: `closet-1` has `shelving-1` hung in it, and `closet-2`, "Walk-in", 2.2 by 2.0 m and 2.44 m
/// high behind `wall-4`, has `shelving-2` and `shelving-3` along its back and `baseCabinet-1` under `wallCabinet-1`.
struct BuiltInClosetTests {
    private let room: Room
    private let oak = SurfaceFinish(kind: .wood, name: "Made-up Oak", source: .lab)

    init() throws {
        room = try fixtureCatalog.room("bedroom-closet-shelves").validated()
    }

    private func form(_ id: String, _ edit: (inout BuiltInForm) -> Void = { _ in }) throws -> BuiltInForm {
        var form = BuiltInForm.changing(try #require(room.placedFeature(id)), in: room)
        edit(&form)
        return form
    }

    // MARK: The fields

    @Test func anUntouchedFormDescribesWhatIsStored() throws {
        #expect(room.allFixedFeatures.count == 5)
        for feature in room.allFixedFeatures {
            let form = try form(feature.id)
            #expect(form.feature(in: room) == feature && form.problem(in: room) == nil)
            #expect(form.closetID == room.closet(holding: feature.id)?.id)
            #expect(form.wallID?.hasPrefix("\(try #require(form.closetID))-wall-") == true)
            #expect(try #require(BuiltInDraft([feature.id], in: room)).notes(in: room).isEmpty)
        }
    }

    /// A stored one stays in its closet, and its answer names none, so an earlier build's history line holds it.
    @Test func aChangeStaysInTheCloset() throws {
        let form = try form("shelving-2") {
            $0.depth.text = "1′ 4″"
            $0.setCloset(nil, in: room)
        }
        #expect(form.closetID == "closet-2")
        guard case .setFixedFeatures(let features, closetID: nil) = form.answer(in: room) else {
            Issue.record("not a change of a stored feature")
            return
        }
        let answered = try room.answering(.setFixedFeatures(features))
        let stored = try #require(answered.closet("closet-2")?.fixedFeature("shelving-2"))
        // Its back stays on the closet's back wall.
        #expect(abs(stored.footprint.depth - 16 * 0.0254) < 1e-9)
        #expect(abs(stored.footprint.center.z - (-2.114 + 8 * 0.0254)) < 1e-6)
        #expect(answered.fixedFeatures.isEmpty)
    }

    @Test func aNewOneGoesIntoTheClosetWhereOneFits() throws {
        for kind in [FixedFeature.Kind.baseCabinet, .shelving, .wallCabinet, .tallCabinet] {
            let form = BuiltInForm.adding(kind, to: room, closetID: "closet-2")
            #expect(form.closetID == "closet-2" && form.problem(in: room) == nil, "\(kind)")
            #expect(BuiltInDraft.one(form).notes(in: room).isEmpty, "\(kind)")
            let answer = try #require(form.answer(in: room))
            let answered = try room.answering(answer)
            #expect(answered.closet("closet-2")?.fixedFeatures?.count == 5 && answered.fixedFeatures.isEmpty)
            #expect(answer == BuiltInDraft.one(form).answer(in: room))
            let line = HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user)
            #expect(line.schemaVersion == HistoryEntry.closetFeaturesSchemaVersion)
        }
        // One the room lacks leaves the room.
        #expect(BuiltInForm.adding(to: room, closetID: "closet-9").closetID == nil)
    }

    @Test func aNewOneMovesBetweenTheRoomAndACloset() throws {
        var form = BuiltInForm.adding(.shelving, to: room)
        #expect(form.closetID == nil && form.kinds.contains(.fireplace))
        form.width.text = "2′ 0″"
        form.blocksFloor = false
        form.setCloset("closet-2", in: room)
        #expect(form.closetID == "closet-2" && form.kind == .shelving && !form.blocksFloor)
        #expect(form.width.text == "2′ 0″" && form.problem(in: room) == nil)
        #expect(form.wallID?.hasPrefix("closet-2-wall-") == true && !form.kinds.contains(.fireplace))
        form.setCloset("closet-9", in: room)
        #expect(form.closetID == "closet-2")
        form.setCloset(nil, in: room)
        #expect(form.closetID == nil && form.wallID?.hasPrefix("wall-") == true)
        #expect(
            form.answer(in: room).map { if case .setFixedFeatures(_, closetID: nil) = $0 { true } else { false } }
                == true)
        // No closet takes a fireplace.
        var fireplace = BuiltInForm.adding(.fireplace, to: room)
        fireplace.setCloset("closet-2", in: room)
        #expect(fireplace.kind == .baseCabinet && fireplace.closetID == "closet-2")
    }

    @Test func theReasonsNameTheCloset() throws {
        let outside = try form("baseCabinet-1") { $0.depth.text = "9′ 0″" }
        #expect(outside.problem(in: room) == "baseCabinet-1 would reach outside Walk-in.")
        let tall = try form("shelving-2") { $0.height.text = "9′ 0″" }
        #expect(tall.problem(in: room) == "shelving-2 would reach above Walk-in's ceiling, which is 8′ 0″ high.")
        let wide = try form("shelving-2") { $0.width.text = "12′ 0″" }
        #expect(wide.problem(in: room) == "shelving-2 doesn't fit there on Wall 3, which is 7′ 2½″ long.")
        let free = try form("baseCabinet-1") {
            $0.setWall(nil, in: room)
            guard case .free(var sides) = $0.place else { return }
            sides[0].distance.text = "x"
            $0.place = .free(sides)
        }
        #expect(free.problem(in: room)?.hasPrefix("Enter the distance from Wall ") == true)
        let walls = try #require(room.space(inCloset: "closet-2")).walls
        #expect(BuiltInText.wall(walls[2], inCloset: "closet-2") == "Wall 3 · 7′ 2½″")
        #expect(BuiltInText.wallSide(inCloset: "closet-2") == "Seen from inside the closet, facing the wall.")
        #expect(BuiltInText.wallSide(inCloset: nil) == DoorText.wallSide)
        #expect(BuiltInText.wall(room.walls[0]) == "wall-1 · 13′ 0″")
    }

    /// Only what is built into the same closet can be in the way.
    @Test func anOverlapIsWithinTheCloset() throws {
        let over = try form("baseCabinet-1") { $0.setWall("closet-2-wall-3", in: room) }
        let notes = BuiltInDraft.one(over).notes(in: room)
        #expect(notes == ["This overlaps shelving-3."])
    }

    @Test func aRunOfAClosetIsChangedTogether() throws {
        let row = try #require(
            BuiltInFinishes.rows(in: room).first { Set($0.featureIDs) == ["shelving-2", "shelving-3"] })
        let choices = BuiltInChoice.choices(for: row.featureIDs, in: room)
        #expect(choices.map(\.featureIDs) == row.featureIDs.map { [$0] } + [row.featureIDs])
        guard case .several(var set)? = BuiltInDraft(row.featureIDs, in: room) else {
            Issue.record("not several")
            return
        }
        #expect(set.closetID == "closet-2" && set.wallID == "closet-2-wall-3")
        set.height.text = "6′ 0″"
        let answered = try room.answering(try #require(BuiltInDraft.several(set).answer(in: room)))
        #expect(
            answered.closet("closet-2")?.fixedFeatures?.prefix(2).allSatisfy { abs($0.height - 1.8288) < 1e-9 } == true)
        set.height.text = "9′ 0″"
        #expect(set.problem(in: room)?.contains("above Walk-in's ceiling") == true)
        // Two closets' shelves are never changed as one.
        #expect(BuiltInDraft(["shelving-1", "shelving-2"], in: room) == nil)
    }

    // MARK: The rows and the scopes

    @Test func theRowsNameTheCloset() {
        #expect(
            BuiltInFinishes.rows(in: room).map(\.title) == [
                "Built-in shelving · shelving-1 · closet-1", "Base cabinet · baseCabinet-1 · Walk-in",
                "Wall cabinet · wallCabinet-1 · Walk-in", "Built-in shelving · Walk-in · 2",
            ])
    }

    @Test func aScopeStaysInItsCloset() throws {
        let scopes = BuiltInFinishes.scopes(for: "shelving-2", in: room)
        #expect(scopes.map(\.featureIDs.count) == [1, 2, 4])
        #expect(scopes.last?.label == "All cabinetry in the closet (4)")
        #expect(scopes.last?.featureIDs.contains("shelving-1") == false)
        let answer = try #require(BuiltInFinishes.answer(oak, for: scopes[1], in: room))
        let answered = try room.answering(answer)
        #expect(BuiltInFinishes.finish(of: scopes[1], in: answered) == .one(oak))
        #expect(BuiltInFinishes.finish(of: scopes[2], in: answered) == .mixed)
        #expect(BuiltInFinishes.answer(oak, for: scopes[1], in: answered) == nil)
    }

    // MARK: The closet itself

    @Test func removingAClosetNamesItsBuiltIns() throws {
        let closets = try #require(room.closets)
        #expect(
            ClosetText.removeNote(closets[0])
                == "Its doors stay in the room. Its 1 built-in goes with it: shelving-1. You can't undo this here. You can "
                + "add the closet again, or attach it again if it came from an imported room, with the built-ins its plan has."
        )
        #expect(ClosetText.removeNote(closets[1]).contains("Its 4 built-ins go with it: shelving-2, shelving-3"))
        #expect(ClosetText.holds(closets[1], items: 1) == "1 item · 4 built-ins")
        #expect(ClosetText.holds(closets[1].withoutFixedFeatures, items: 0) == "No items")
        #expect(BuiltInText.removeQuestion(["shelving-2"], closet: closets[1]) == "Remove shelving-2 from Walk-in?")
        #expect(BuiltInText.standsIn(closets[1]) == "In Walk-in.")
    }

    /// A closet's new shape or ceiling that would leave a built-in outside it says which.
    @Test func aClosetThatNoLongerHoldsABuiltInSaysWhich() throws {
        let walkIn = try #require(room.closet("closet-2"))
        var form = ClosetForm.changing(walkIn, in: room)
        form.ceiling.text = "7′ 0″"
        #expect(form.problem(in: room) == nil)
        form.ceiling.text = "6′ 10″"
        #expect(
            form.problem(in: room)
                == "shelving-2, shelving-3 and wallCabinet-1 would no longer fit the closet. Change or remove them under "
                + "Built-ins first.")
        form = ClosetForm.changing(walkIn, in: room)
        form.depth.text = "6′ 0″"
        #expect(
            form.problem(in: room)
                == "shelving-2 and shelving-3 would no longer fit the closet. Change or remove them under Built-ins first."
        )
    }

    // MARK: A move asked for in words

    /// An item in the closet stops at the closet's cabinet, as one in the room stops at the room's (decision 1219).
    @Test func aMoveStopsAtAClosetsCabinet() throws {
        var layout = try fixtureCatalog.layout(room: "bedroom-closet-shelves", variant: "dresser-on-shelves")
        let index = try #require(layout.items.firstIndex { $0.id == "dresser-2" })
        layout.items[index].position = Vec2(x: 0.5, z: -1.0)
        let isRight = layout.items[index].footprint.right.x > 0
        let outcome = DirectEdits.resolve(
            .move(itemID: "dresser-2", direction: isRight ? .right : .left, distance: 1.2), in: layout,
            room: try PreparedRoom(room))
        guard case .resolved(let move) = outcome, case .move(_, let position) = move.operation else {
            Issue.record("not moved: \(outcome)")
            return
        }
        #expect(abs(position.x - 1.25) < 1e-6)
        #expect(move.notes.contains { $0.contains("baseCabinet-1") })
    }
}
