import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Putting a saved piece on its item, the made-up suggestion script, and the sheet's words (decisions 872 and 873).
struct SuggestionUseTests {
    static func item(_ kind: FurnitureKind, _ size: ItemSize, yaw: Double = 0) -> PlacedItem {
        PlacedItem(
            id: "\(kind.rawValue)-1", kind: kind, name: "Item", size: size, position: Vec2(x: 2, z: 2),
            yawDegrees: yaw, placedBy: .user)
    }

    static func piece(_ kind: FurnitureKind, _ size: ItemSize) -> Piece {
        Piece(id: "made-up-piece", name: "Made-Up Piece", kind: kind, size: size, status: .considering)
    }

    @Test func aSofaIsSetAlone() {
        let item = Self.item(.sofa, ItemSize(width: 2.2, depth: 0.95, height: 0.85))
        let piece = Self.piece(.sofa, ItemSize(width: 2.18, depth: 0.97, height: 0.79))
        #expect(
            SuggestionUse.operations(item: item, piece: piece) == [
                .setPiece(itemID: item.id, piece: PieceAssignment(piece))
            ])
    }

    @Test func aRugGivenAcrossIsTurnedAQuarter() {
        let item = Self.item(.rug, ItemSize(width: 3.1, depth: 2.2, height: 0.01), yaw: 300)
        let piece = Self.piece(.rug, ItemSize(width: 2.18, depth: 3.1, height: 0.01))
        let operations = SuggestionUse.operations(item: item, piece: piece)
        #expect(operations.count == 2)
        #expect(operations.last == .rotate(itemID: item.id, yawDegrees: 30))
    }

    @Test func aRugGivenAlongIsNotTurned() {
        let item = Self.item(.rug, ItemSize(width: 3.1, depth: 2.2, height: 0.01))
        let piece = Self.piece(.rug, ItemSize(width: 3.05, depth: 2.2, height: 0.01))
        #expect(SuggestionUse.operations(item: item, piece: piece).count == 1)
    }

    @Test func useForAGroupSetsThePieceOnEveryItemInOneStep() {
        let first = PlacedItem(
            id: "armchair-1", kind: .armchair, name: "Armchair", size: ItemSize(width: 0.85, depth: 0.85, height: 0.85),
            position: Vec2(x: 1, z: 1), yawDegrees: 0, placedBy: .user)
        var second = first
        second.id = "reading-chair-1"
        second.size = ItemSize(width: 0.8, depth: 0.8, height: 0.85)
        let piece = Self.piece(.armchair, ItemSize(width: 0.82, depth: 0.84, height: 0.8))
        #expect(
            SuggestionUse.operations(items: [first, second], piece: piece) == [
                .setPiece(itemID: "armchair-1", piece: PieceAssignment(piece)),
                .setPiece(itemID: "reading-chair-1", piece: PieceAssignment(piece)),
            ])
    }

    @Test func useForAGroupOfRugsTurnsEachThatNeedsIt() {
        let along = Self.item(.rug, ItemSize(width: 2.2, depth: 3.1, height: 0.01))
        var across = Self.item(.rug, ItemSize(width: 3.1, depth: 2.2, height: 0.01), yaw: 300)
        across.id = "rug-2"
        let piece = Self.piece(.rug, ItemSize(width: 2.18, depth: 3.1, height: 0.01))
        #expect(
            SuggestionUse.operations(items: [along, across], piece: piece) == [
                .setPiece(itemID: along.id, piece: PieceAssignment(piece)),
                .setPiece(itemID: "rug-2", piece: PieceAssignment(piece)),
                .rotate(itemID: "rug-2", yawDegrees: 30),
            ])
    }

    @Test func stepNameForSeveralItems() {
        #expect(SuggestionUse.stepName(itemIDs: ["sofa-1"]) == "Choose Piece for sofa-1")
        #expect(SuggestionUse.stepName(itemID: "sofa-1") == "Choose Piece for sofa-1")
        #expect(
            SuggestionUse.stepName(itemIDs: ["armchair-1", "reading-chair-1"])
                == "Choose Piece for armchair-1 and reading-chair-1")
        #expect(
            SuggestionUse.stepName(itemIDs: ["chair-1", "chair-2", "chair-3", "chair-4", "chair-5"])
                == "Choose Piece for chair-1 and 4 more")
        #expect(SuggestionUse.stepName(itemIDs: ["a", "b", "c"]) == "Choose Piece for a and 2 more")
    }

    @Test func aTargetMayRememberAGroup() {
        let alone = SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "sofa-1")
        #expect(alone.otherItemIDs.isEmpty)
        #expect(alone.itemIDs == ["sofa-1"])
        let group = SuggestionTarget(
            roomSlug: "living-rect", variant: "good", itemID: "armchair-1", otherItemIDs: ["reading-chair-1"])
        #expect(group.itemIDs == ["armchair-1", "reading-chair-1"])
        #expect(group != SuggestionTarget(roomSlug: "living-rect", variant: "good", itemID: "armchair-1"))
    }

    @Test func theScriptInstallsTheFeedAndItsJudgments() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let script = try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
        let profile = SuggestionMatcherTests.profile(id: "japandi", version: 2)
        try script.install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [profile])
        // The made-up feed's 45, the unsized feed's 3 (decision 986) and one rug sold in six sizes (decision 1141).
        #expect(try store.products().count == 49)
        let judgments = try store.judgments()
        #expect(judgments.count == script.judgments.count)
        let id = SuggestionNormalizer.productID(source: "made-up", itemID: "MU-0001")
        #expect(judgments[id]?.profileVersions == ["japandi": 2])
        #expect(SuggestionMatcher.style(of: judgments[id], under: profile) == .typical)
    }

    @Test func dollarsAsTyped() {
        #expect(SuggestionSheetText.dollars("2000") == 2000)
        #expect(SuggestionSheetText.dollars("$2,000") == 2000)
        #expect(SuggestionSheetText.dollars("1,250.50") == Decimal(string: "1250.50"))
        #expect(SuggestionSheetText.dollars("2000 USD") == 2000)
        #expect(SuggestionSheetText.dollars("20,00") == nil)
        #expect(SuggestionSheetText.dollars("0") == nil)
        #expect(SuggestionSheetText.dollars("two grand") == nil)
        #expect(SuggestionSheetText.budget(Money(amount: 2000, currency: "USD")) == "2,000")
    }

    /// With no product shown there is nothing to credit (decision 2070).
    @Test func noProductsHaveNoFooter() {
        #expect(SuggestionSheetText.footer(sources: []) == nil)
    }

    /// An imported piece is not on the item until the owner puts it there (decision 2064).
    @Test func aSavedPieceSaysItIsNotOnTheItemYet() {
        #expect(
            SuggestionSheetText.saved(for: "sofa-1", room: "Living Room", layout: "good")
                == "Saved in Pieces, not on sofa-1 yet (Living Room / good)")
        #expect(
            SuggestionSheetText.importHelp(for: "sofa-1")
                == "Import its page as a piece. You then choose whether to use it for sofa-1.")
        #expect(SuggestionSheetText.dontUseHelp("sofa-1") == "Keep the piece in Pieces and leave sofa-1 as it is")
    }

    @Test func footerNamesTheMadeUpFeed() {
        #expect(
            SuggestionSheetText.footer(sources: ["a made-up feed"])
                == "Products from a made-up feed. Prices as last seen; check the page.")
    }

    @Test func theStudioShowsOnlyWhatASourceAllows() {
        let shown = SuggestionMatcherTests.product("a")
        var unknown = SuggestionMatcherTests.product("b")
        unknown.sources = [ProductSourceRef(source: "some-network", itemID: "b")]
        #expect(
            SuggestionSources.showable(
                [shown, unknown], registry: SourceRegistry(sources: [MadeUpFeedSource()]), now: Date()
            ).map(
                \.id) == ["a"])
    }
}
