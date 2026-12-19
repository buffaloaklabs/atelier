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

    @Test func footerNamesTheMadeUpFeed() {
        #expect(
            SuggestionSheetText.footer(sources: ["made-up", "made-up"])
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
