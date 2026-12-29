import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The changes not kept, over `living-rect/good` and made-up products (decision 2111).
struct ChangeSessionTests {
    private let room: PreparedRoom
    private let layout: Layout

    init() throws {
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func piece(_ product: String, on itemIDs: [String]) throws -> ChangedPiece {
        let first = try #require(layout.item(itemIDs[0]))
        let candidate = SuggestionCandidate(
            product: ProductPlanBuilderTests.product(product, like: first), judgment: nil, sizeCloseness: 1,
            swapped: false, style: .noProfile, tasteMatches: [], score: 1, heightPosition: nil, fit: nil)
        var item = try #require(ProductPreview.items(of: [(itemIDs, candidate)], in: layout).first)
        item.piece.id = "change-\(product)"
        return ChangedPiece(
            item: item, entry: nil, match: LookMatch(productID: product, quality: .good),
            room: ProductPreviewRoom.make(placing: [item], in: layout, room: room, profile: nil, replacing: true))
    }

    private func composed(_ session: ChangeSession, on edited: Layout? = nil) -> ChangeSession.Composed {
        session.composed(on: edited ?? layout, room: room, profile: nil)
    }

    @Test func changesStandInTheRoomAndUndoTakesOneBack() throws {
        var session = ChangeSession(roomSlug: "living-rect", variant: "good")
        let (sofa, chair) = (UUID(), UUID())
        #expect(session.begin(sofa, itemIDs: ["sofa-1"], words: "rounder").isEmpty)
        _ = session.begin(chair, itemIDs: ["armchair-1"], words: "green")
        #expect(composed(session).layout == layout && !session.hasProposals)
        session.show(.product(try piece("a", on: ["sofa-1"])), in: sofa)
        session.show(.product(try piece("b", on: ["sofa-1"])), in: sofa)
        session.show(.product(try piece("c", on: ["armchair-1"])), in: chair)
        let both = composed(session)
        #expect(both.layout.item("sofa-1")?.pieceID == "change-b")
        #expect(both.pieces.map(\.id) == ["change-b", "change-c"])
        #expect(both.proposed == ["sofa-1", "armchair-1"])
        #expect(session.change(sofa)?.seen == ["a", "b"])
        session.update(sofa) { _ = $0.trail.undo() }
        #expect(composed(session).layout.item("sofa-1")?.pieceID == "change-a")
        session.update(sofa) { _ = $0.trail.restore() }
        let one = composed(session)
        #expect(one.layout.item("sofa-1") == layout.item("sofa-1"))
        #expect(one.layout.item("armchair-1")?.pieceID == "change-c")
        #expect(session.composed(on: layout, room: room, profile: nil, only: [sofa]).layout == layout)
    }

    /// A piece turned and then changed again stays turned.
    @Test func aTurnBetweenTwoProductsStays() throws {
        var session = ChangeSession(roomSlug: "living-rect", variant: "good")
        let id = UUID()
        _ = session.begin(id, itemIDs: ["armchair-1"], words: "green")
        let yaw = Angle.normalized(try #require(layout.item("armchair-1")).yawDegrees + 180)
        session.show(.product(try piece("a", on: ["armchair-1"])), in: id)
        session.show(.edit([.rotate(itemID: "armchair-1", yawDegrees: yaw)], title: "Turn"), in: id)
        session.show(.product(try piece("b", on: ["armchair-1"])), in: id)
        let made = composed(session)
        #expect(made.layout.item("armchair-1")?.pieceID == "change-b")
        #expect(made.layout.item("armchair-1")?.yawDegrees == yaw)
        #expect(session.change(id)?.product?.item.piece.id == "change-b")
    }

    @Test func aPieceTheMacTookAwayOrLockedEndsItsChangeAlone() throws {
        var session = ChangeSession(roomSlug: "living-rect", variant: "good")
        let (sofa, chair) = (UUID(), UUID())
        _ = session.begin(sofa, itemIDs: ["sofa-1"], words: "rounder")
        _ = session.begin(chair, itemIDs: ["armchair-1"], words: "green")
        session.show(.product(try piece("a", on: ["sofa-1"])), in: sofa)
        session.show(.product(try piece("c", on: ["armchair-1"])), in: chair)
        var gone = layout
        gone.items.removeAll { $0.id == "armchair-1" }
        #expect(composed(session, on: gone).ended == [chair])
        #expect(composed(session, on: gone).proposed == ["sofa-1"])
        var locked = layout
        let index = try #require(locked.items.firstIndex { $0.id == "sofa-1" })
        locked.items[index].locked = true
        let made = composed(session, on: locked)
        #expect(made.ended == [sofa])
        #expect(made.layout.item("sofa-1") == locked.item("sofa-1"))
        #expect(made.pieces.map(\.id) == ["change-c"])
    }

    @Test func askingAgainKeepsWhatWasShownAndAPartOfASetEndsTheSet() throws {
        var session = ChangeSession(roomSlug: "living-rect", variant: "good")
        let (first, again, alone) = (UUID(), UUID(), UUID())
        let set = ["armchair-1", "reading-chair-1"]
        _ = session.begin(first, itemIDs: set, words: "green")
        session.show(.product(try piece("a", on: set)), in: first)
        #expect(session.begin(again, itemIDs: set.reversed(), words: "greener").isEmpty)
        #expect(session.changes.count == 1 && session.change(again)?.words == "greener")
        #expect(session.change(again)?.product != nil && session.change(first) == nil)
        #expect(session.begin(alone, itemIDs: ["armchair-1"], words: "blue").map(\.id) == [again])
        #expect(session.changes.map(\.id) == [alone])
        #expect(session.change(of: ["reading-chair-1"]) == nil)
    }

    @Test func likePiecesMatchAndALockedOneIsLeftOut() throws {
        var chairs = layout
        let chair = try #require(layout.item("armchair-1"))
        for number in 7...9 {
            var copy = chair
            copy.id = "armchair-\(number)"
            copy.locked = number == 9
            chairs.items.append(copy)
        }
        #expect(
            ChangeSession.matchingSet(of: "armchair-1", in: chairs) == ["armchair-1", "armchair-7", "armchair-8"])
        #expect(ChangeSession.matchingSet(of: "armchair-1", in: chairs, limit: 2) == ["armchair-1"])
        #expect(ChangeSession.matchingSet(of: "sofa-1", in: chairs) == ["sofa-1"])
        #expect(ChangeSession.matchingSet(of: "no-such-item", in: chairs).isEmpty)
    }
}
