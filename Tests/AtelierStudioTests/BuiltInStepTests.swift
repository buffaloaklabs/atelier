import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// An undo step that holds a change of a room's built-ins (decision 1911), over the made-up `dining-cabinets` and
/// `bedroom-closet-shelves`.
struct BuiltInStepTests {
    private let room: Room

    init() throws {
        room = try fixtureCatalog.room("dining-cabinets").validated()
    }

    private func step(_ answer: RoomAnswer, in room: Room) throws -> (step: BuiltInStep, after: Room) {
        let after = try room.answering(answer)
        return (try #require(BuiltInStep(answer, from: room, to: after)), after)
    }

    /// Everything an answer alone would lose comes back: the uid, the finish, where it came from and its place in the list.
    @Test func aRemovalComesBackWhole() throws {
        var room = room
        room.fixedFeatures[1].sourceUID = "made-up-uid"
        room.fixedFeatures[1].origin = .inferred
        room = try room.validated()
        let ids = [room.fixedFeatures[1].id, room.fixedFeatures[3].id]
        let (step, after) = try step(BuiltInChanges.removal(of: ids, in: room), in: room)
        #expect(step.name == "Remove 2 Built-Ins")
        let undone = try #require(step.applied(to: after, undoing: true))
        #expect(undone == room)
        #expect(step.applied(to: undone, undoing: false) == after)
        #expect(step.answers(undoing: true) == [.setFixedFeatures(ids.compactMap(room.placedFeature), closetID: nil)])
        #expect(step.answers(undoing: false) == [BuiltInChanges.removal(of: ids, in: room)])
    }

    @Test func aRemovalFromTheClosetsComesBackToEach() throws {
        let room = try fixtureCatalog.room("bedroom-closet-shelves").validated()
        let ids = room.allFixedFeatures.map(\.id)
        let (step, after) = try step(BuiltInChanges.removal(of: ids, in: room), in: room)
        #expect(after.allFixedFeatures.isEmpty)
        #expect(step.applied(to: after, undoing: true) == room)
        let closets = step.answers(undoing: true).map { answer -> String? in
            if case .setFixedFeatures(_, let closetID) = answer { closetID } else { nil }
        }
        #expect(closets == ["closet-1", "closet-2"])
        // The closet has another shape: nothing is put back.
        var reshaped = after
        reshaped.closets?.removeFirst()
        #expect(step.applied(to: reshaped, undoing: true) == nil)
    }

    /// A finish is on no undo step, so one given after a move stays when the move is taken back.
    @Test func aChangeKeepsAFinishGivenSince() throws {
        var form = BuiltInForm.changing(try #require(room.placedFeature("baseCabinet-2")), in: room)
        form.height.text = "3′ 1″"
        let (step, after) = try step(try #require(form.answer(in: room)), in: room)
        #expect(step.name == "Change baseCabinet-2")
        #expect(step.applied(to: after, undoing: true) == room)
        let oak = SurfaceFinish(kind: .wood, name: "Made-up Oak", source: .lab)
        let finished = try after.answering(
            .featureFinishes(featureIDs: ["baseCabinet-2"], body: .set(oak), counter: .keep))
        let undone = try #require(step.applied(to: finished, undoing: true)?.placedFeature("baseCabinet-2"))
        let before = try #require(room.placedFeature("baseCabinet-2"))
        #expect(undone.bodyFinish == oak && undone.height == before.height)
    }

    /// A top's finish that a change of kind took comes back with the kind.
    @Test func aTopsFinishComesBackWithItsKind() throws {
        let before = try #require(room.fixedFeatures.first { $0.kind == .baseCabinet })
        let stone = SurfaceFinish(kind: .tile, name: "Made-up Stone", source: .lab)
        let room = try room.answering(.featureFinishes(featureIDs: [before.id], body: .keep, counter: .set(stone)))
        var changed = try #require(room.placedFeature(before.id))
        changed.kind = .wallCabinet
        let (step, after) = try step(.setFixedFeatures([changed]), in: room)
        #expect(after.placedFeature(before.id)?.counterFinish == nil)
        #expect(step.applied(to: after, undoing: true) == room)
    }

    @Test func aStepTheRoomHasMovedPastIsNotApplied() throws {
        var form = BuiltInForm.changing(try #require(room.placedFeature("baseCabinet-2")), in: room)
        form.height.text = "3′ 1″"
        let (change, changed) = try step(try #require(form.answer(in: room)), in: room)
        // Another change of the same cabinet, one of its removal, and one of another cabinet, which is no matter.
        var other = BuiltInForm.changing(try #require(changed.placedFeature("baseCabinet-2")), in: changed)
        other.height.text = "3′ 2″"
        let again = try changed.answering(try #require(other.answer(in: changed)))
        #expect(change.applied(to: again, undoing: true) == nil)
        #expect(
            change.applied(
                to: try changed.answering(BuiltInChanges.removal(of: ["baseCabinet-2"], in: changed)), undoing: true)
                == nil)
        let elsewhere = try changed.answering(BuiltInChanges.removal(of: ["island-1"], in: changed))
        let undone = try #require(change.applied(to: elsewhere, undoing: true))
        #expect(undone.placedFeature("island-1") == nil)
        #expect(undone.placedFeature("baseCabinet-2") == room.placedFeature("baseCabinet-2"))

        // A plan brought the removed cabinet back under another ID: undoing the removal would make two of it.
        var linked = room
        linked.fixedFeatures[0].sourceUID = "made-up-uid"
        let (removal, without) = try step(
            BuiltInChanges.removal(of: [linked.fixedFeatures[0].id], in: linked), in: linked)
        var twin = linked.fixedFeatures[0]
        twin.id = "baseCabinet-40"
        var found = without
        found.fixedFeatures.append(twin)
        #expect(removal.applied(to: found, undoing: true) == nil)
    }

    @Test func aLayoutThatNowFailsIsNamed() {
        #expect(BuiltInText.nowFails([]) == nil)
        #expect(
            BuiltInText.nowFails(["good"])
                == "The layout “good” now fails a hard rule. Nothing in it was moved. Open it and use Repair.")
        #expect(
            BuiltInText.nowFails(["good", "cozy"])
                == "The layouts “good” and “cozy” now fail a hard rule. Nothing in them was moved. Open each one and use "
                + "Repair.")
    }
}
