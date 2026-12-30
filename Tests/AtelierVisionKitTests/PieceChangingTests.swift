import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// Change Pieces' state (decision 2115), told what was heard and when: no microphone and no Mac.
struct PieceChangingTests {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let layout: Layout

    init() throws {
        layout = try placementLayout([
            placementItem("sofa-1", .sofa, width: 2, depth: 0.9, x: 2, z: 4),
            placementItem("dining-chair-1", .diningChair, width: 0.5, depth: 0.5, x: 1, z: 1),
            placementItem("dining-chair-2", .diningChair, width: 0.5, depth: 0.5, x: 2, z: 1),
            placementItem("wall-art-1", .wallArt, width: 0.5, depth: 0.03, x: 3, z: 1, elevation: 1.4, mount: .wall),
        ])
    }

    private func at(_ seconds: Double) -> Date { start.addingTimeInterval(seconds) }

    /// The session with a request for `itemID` sent, and its ID.
    private func asked(_ itemID: String = "sofa-1") throws -> (PieceChanging, UUID) {
        var session = PieceChanging()
        session.select(itemID, in: layout, at: start)
        let id = UUID()
        let said = session.say("Something greener", id: id, sendID: UUID(), at: start)
        guard case .request? = said else { throw Problem.noRequest }
        return (session, id)
    }

    private enum Problem: Error { case noRequest }

    private func state(
        _ id: UUID, _ phase: ChangeState.Phase, _ items: [String] = ["sofa-1"], canUndo: Bool = false
    ) -> MacChange {
        .state(ChangeState(id: id, itemIDs: items, phase: phase, line: "Made up", canUndo: canUndo))
    }

    @Test func aPieceIsChosenWithItsLikeAndListenedTo() {
        var session = PieceChanging()
        session.select("dining-chair-2", in: layout, at: start)
        #expect(session.selection == ["dining-chair-1", "dining-chair-2"] && session.isListening)
        session.select("wall-art-1", in: layout, at: start)
        #expect(session.focus == "wall-art-1" && session.selection == ["wall-art-1"])
        session.deselect()
        #expect(session.selection.isEmpty && !session.isListening)
    }

    @Test func aSentenceIsOverAfterAPauseAndSilenceIsNeverSent() {
        var session = PieceChanging()
        session.select("sofa-1", in: layout, at: start)
        session.hear("something", at: at(1))
        #expect(session.sentence(at: at(2)) == nil)
        session.hear("something greener", at: at(2.2))
        #expect(session.sentence(at: at(3.5)) == nil)
        #expect(session.sentence(at: at(3.8)) == "something greener")
        #expect(!session.isListening)

        session.listen(at: at(10))
        #expect(session.sentence(at: at(21)) == nil && session.isListening)
        #expect(session.sentence(at: at(23)) == nil && !session.isListening)
        #expect(session.say("  \n", id: UUID(), sendID: UUID(), at: at(24)) == nil && session.changes.isEmpty)
    }

    @Test func theFixedPhrasesActOnTheChangeAndOnlyWithOne() throws {
        var idle = PieceChanging()
        idle.select("sofa-1", in: layout, at: start)
        #expect(idle.say("Undo", id: UUID(), sendID: UUID(), at: start) == nil)
        // With no change open, one that asks for something is a request.
        guard case .request? = idle.say("Turn it around", id: UUID(), sendID: UUID(), at: start) else {
            Issue.record("the turn was dropped")
            return
        }
        var (session, id) = try asked()
        for (words, kind) in [
            ("Keep it.", ChangeAction.Kind.keep), ("Undo that, please", .undo), ("Put the old one back", .restore),
            ("OK, show me another one", .another), ("Turn it around!", .turn), ("Never mind.", .cancel),
        ] {
            #expect(
                session.say(words, id: UUID(), sendID: UUID(), at: start)
                    == .action(ChangeAction(kind, changeID: id)), "\(words)")
        }
        // More than the phrase is a request.
        #expect(SpokenPhrases.action(in: "Keep it but in green") == nil)
        #expect(SpokenPhrases.action(in: "Turn it to face the window") == nil)
    }

    /// Thumbs (decision 2121).
    @Test func aThumbIsForThePieceInTheRoomAndOnlyWhereTheMacOffersIt() {
        var layout = layout
        for index in layout.items.indices where layout.items[index].kind == .diningChair {
            layout.items[index].pieceID = "old-chair"
        }
        var session = PieceChanging()
        session.select("dining-chair-2", in: layout, at: start)
        #expect(!session.takesThumb && session.pressThumb(up: true) == nil)
        session.received(.thumbs(PieceThumbs(offered: ["old-chair", "new-chair"], up: ["new-chair"])), at: start)
        func old(_ isUp: Bool?) -> PieceThumb { PieceThumb(pieceID: "old-chair", isUp: isUp) }
        #expect(session.takesThumb && session.isUp == nil)
        #expect(session.pressThumb(up: true) == old(true) && session.isUp == true)
        #expect(session.pressThumb(up: false) == old(false) && session.isUp == false)
        #expect(session.pressThumb(up: false) == old(nil) && session.isUp == nil)
        for (words, isUp) in [
            ("I like it!", true), ("I don't like this one", false), ("I love it", true), ("i dont like it", false),
        ] {
            #expect(session.say(words, id: UUID(), sendID: UUID(), at: start) == .thumb(old(isUp)))
            #expect(session.isUp == isUp && session.changes.isEmpty)
        }
        // The Mac's new piece is the one meant only once it is in the room.
        for index in layout.items.indices where layout.items[index].pieceID != nil {
            layout.items[index].pieceID = "new-chair"
        }
        session.shows(layout)
        #expect(session.isUp == true && session.pressThumb(up: true) == PieceThumb(pieceID: "new-chair", isUp: nil))
        // More than the phrase is a request, and so is one about a piece that may have none.
        #expect(SpokenPhrases.isLiked(in: "I like it but in green") == nil)
        session.select("sofa-1", in: layout, at: start)
        guard case .request? = session.say("I don't like it", id: UUID(), sendID: UUID(), at: start) else {
            Issue.record("the words were dropped")
            return
        }
    }

    @Test func thePiecePinchedIsNamedFirst() {
        var session = PieceChanging()
        session.select("dining-chair-2", in: layout, at: start)
        guard case .request(let request)? = session.say("Just this one", id: UUID(), sendID: UUID(), at: start) else {
            Issue.record("no request")
            return
        }
        #expect(request.itemIDs == ["dining-chair-2", "dining-chair-1"])
    }

    @Test func aPieceTakenAwayIsChosenByItsChange() throws {
        var (session, id) = try asked()
        session.received(state(id, .shown, canUndo: true), at: at(1))
        session.deselect()
        var without = layout
        without.items.removeAll { $0.id == "sofa-1" }
        session.select("sofa-1", in: without, at: at(2))
        #expect(session.focus == "sofa-1" && session.current?.state.id == id)
        session.received(state(id, .ended), at: at(3))
        session.deselect()
        session.select("sofa-1", in: without, at: at(4))
        #expect(session.focus == nil)
    }

    /// The app starts the microphone whenever `voice` changes, so beginning to hear may not change it (decision 2117).
    @Test func hearingBeginsWithoutStartingAnotherListening() {
        var session = PieceChanging()
        session.select("sofa-1", in: layout, at: start)
        let voice = session.voice
        session.listeningBegan(at: at(10))
        #expect(session.voice == voice)
        let early = session.sentence(at: at(15))
        #expect(early == nil && session.isListening)
        let late = session.sentence(at: at(10 + PieceChanging.patience))
        #expect(late == nil && !session.isListening)
        // Another piece pinched is another listening, so the first one's words are not its.
        session.select("sofa-1", in: layout, at: at(30))
        let second = session.voice
        session.select("dining-chair-2", in: layout, at: at(31))
        #expect(second != voice && session.voice != second)
    }

    @Test func aMacSendingALargeModelIsNotSilent() throws {
        var (session, _) = try asked()
        session.linkHeard(at: at(18))
        session.checkSilence(at: at(30))
        #expect(session.muted == ["sofa-1"])
        session.checkSilence(at: at(38))
        #expect(session.muted.isEmpty)
    }

    @Test func aPieceIsMutedAtOnceAndUntilTheMacHasAnAnswer() throws {
        var (session, id) = try asked("dining-chair-1")
        let both: Set = ["dining-chair-1", "dining-chair-2"]
        #expect(session.muted == both && session.spinning == both)
        #expect(session.buttons(isConnected: true) == [.cancel])
        // Only this one, says the Mac.
        session.received(state(id, .working, ["dining-chair-1"]), at: at(1))
        #expect(session.muted == ["dining-chair-1"] && session.selection == ["dining-chair-1"])
        session.received(state(id, .asking, ["dining-chair-1"]), at: at(2))
        #expect(session.muted == ["dining-chair-1"] && session.spinning.isEmpty)
        session.received(state(id, .shown, ["dining-chair-1"], canUndo: true), at: at(3))
        #expect(session.muted.isEmpty && session.open == ["dining-chair-1"])
        #expect(session.buttons(isConnected: true) == [.keep, .another, .undo, .speak, .type])
        #expect(session.buttons(isConnected: false).isEmpty)
        session.received(state(id, .kept, ["dining-chair-1"], canUndo: true), at: at(4))
        #expect(session.buttons(isConnected: true) == [.undo, .speak, .type] && session.open.isEmpty)
    }

    @Test func aNewerRequestTakesThePieceAndLateWordsOfTheOldOneArePassedOver() throws {
        var (session, old) = try asked()
        let new = UUID()
        _ = session.say("Actually blue", id: new, sendID: UUID(), at: at(1))
        session.received(state(old, .shown), at: at(2))
        #expect(session.changes.map(\.state.id) == [new] && session.muted == ["sofa-1"])
    }

    @Test func aSilentMacAndADroppedOneGiveThePieceBackItsColor() throws {
        var (session, id) = try asked()
        session.received(state(id, .working), at: at(15))
        session.checkSilence(at: at(30))
        #expect(session.muted == ["sofa-1"])
        session.checkSilence(at: at(35))
        #expect(session.muted.isEmpty && session.current?.state.line == PieceChangingText.silent)
        // It was only slow.
        session.received(state(id, .working), at: at(36))
        #expect(session.muted == ["sofa-1"])
        session.disconnected()
        #expect(session.current?.state.phase == .failed && session.muted.isEmpty)
        session.received(state(id, .shown, canUndo: true), at: at(90))
        #expect(session.current?.state.phase == .shown)
    }

    @Test func theAmountIsAskedOnceAndSaidInDollars() {
        var session = PieceChanging()
        #expect(!session.asksAmount)
        var terms = ChangeTerms(modelCents: 30, offers: [0, 100], usual: nil, left: nil, monthLeft: 1_880)
        session.received(.terms(terms), at: start)
        #expect(session.asksAmount)
        #expect(PieceChangingText.amount(terms).contains("$0.30") && PieceChangingText.amount(terms).contains("$18.80"))
        // The first tap takes the question away, so a second allows no more.
        #expect(session.allow(100) && !session.allow(100) && session.terms?.left == 100)
        session.askForMore()
        #expect(session.offers == [100] && session.allow(100) && session.terms?.left == 200 && session.offers.isEmpty)
        terms.left = 0
        session.received(.terms(terms), at: start)
        #expect(!session.asksAmount && PieceChangingText.left(terms) == "Free models only.")
        #expect([5, 100, 1_005].map(PieceChangingText.dollars) == ["$0.05", "$1", "$10.05"])
    }

    /// Over a low piece, and clear of one too tall or too high for that, toward the room's middle.
    @Test func theCardNeverHidesWhatIsBeingChanged() throws {
        func place(_ height: Double, y: Double = 0, owner: Vec2? = Vec2(x: 4, z: 1)) -> ChangeCardPlace {
            let item = placementItem(
                "a", .bookshelf, width: 1, depth: 0.4, height: height, x: 1, z: 1, yaw: 90, elevation: y)
            return PieceChanging.cardPlace(
                of: PlacedPiece(itemID: "a", kind: .bookshelf, size: item.size, pose: ItemPose(item: item), model: nil),
                owner: owner, middle: Vec2(x: 2, z: 3))
        }
        let over = place(0.8, owner: nil)
        #expect(over == ChangeCardPlace(point: SIMD3(1, 0.8 + 0.32, 1)))
        #expect(abs(over.middle(width: 1, height: 0.9).y - (over.point.y + 0.3)) < 1e-9)
        // Turned 90°, its 1 m width lies along z and its 0.4 m depth along x, toward the owner.
        for beside in [place(2), place(0.7, y: 1.2), place(2, owner: nil)] {
            let middle = beside.middle(width: 1.2, height: 0.9)
            #expect(abs(middle.x - 1.3) < 1e-9 && middle.y == 1.35 && abs(middle.z - (1 + 0.6 + 0.6)) < 1e-9)
        }
        let under = place(0.2, y: 2.4).middle(width: 1.2, height: 0.9)
        // Out from the wall it hangs on, and a large one reaches down.
        #expect(abs(under.x - (1 + 0.2 + 0.15)) < 1e-9 && abs(under.y - (1.35 - 0.3)) < 1e-9 && under.z == 1)
    }
}
