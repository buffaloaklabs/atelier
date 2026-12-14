import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Matching an item to the index's products (decision 870), over made-up products.
struct SuggestionMatcherTests {
    static let sofa = PlacedItem(
        id: "sofa-1", kind: .sofa, name: "Sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
        position: Vec2(x: 2, z: 4), yawDegrees: 180, placedBy: .user)

    static func profile(id: String = "japandi", version: Int = 1, heightBias: ProfileSelection.HeightBias? = nil)
        -> DesignProfile
    {
        DesignProfile(
            id: id, title: "Made-Up \(id)", kind: .style, summary: "A made-up profile.", version: version,
            sources: [], tendencies: [], allowsRugsOffDirections: false, allowsAngledFurniture: false,
            selection: ProfileSelection(favoredKinds: [], avoidedKinds: [], heightBias: heightBias),
            palette: [], materials: ["oak", "linen", "paper"], arrangement: [], avoid: [])
    }

    static func product(
        _ id: String, kind: FurnitureKind = .sofa, width: Double? = 2.2, depth: Double? = 0.95,
        height: Double? = 0.85, heldOut: Bool = false, price: Decimal? = 1500, currency: String = "USD",
        maker: String = "Made-Up Maker"
    ) -> SuggestionProduct {
        SuggestionProduct(
            id: id, sources: [ProductSourceRef(source: "made-up", itemID: id)], identifiers: [], name: "Made-Up \(id)",
            maker: maker, category: nil, kindReading: .kind(kind),
            size: width == nil && depth == nil
                ? nil : ProductSize(width: width, depth: depth, height: height, readFrom: .fields, heldOut: heldOut),
            prices: price.map {
                [
                    PriceSighting(
                        price: Money(amount: $0, currency: currency), seenAt: Date(),
                        pageURL: "https://shop.example.com/\(id)")
                ]
            } ?? [],
            pageURL: "https://shop.example.com/\(id)", photoURL: nil)
    }

    static func judged(
        _ id: String, _ verdict: StyleVerdict, profile: String = "japandi", version: Int = 1,
        materials: [String] = ["oak", "linen"]
    ) -> (String, SuggestionJudgmentLine) {
        (
            id,
            SuggestionJudgmentLine(
                productID: id,
                judgment: StyleJudgment(
                    verdicts: [profile: verdict], kind: .sofa, notFurniture: false, materials: materials,
                    visualWeight: .light, legs: .exposed, ornament: .none, droppedMaterials: 0),
                model: "stand-in", promptVersion: 2, promptHash: "h", profileVersions: [profile: version],
                photoSHA256: nil, date: Date())
        )
    }

    private func ids(_ list: SuggestionList) -> [String] { list.candidates.map(\.product.id) }

    @Test func onlyTheItemsKind() {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil),
            products: [Self.product("a"), Self.product("b", kind: .loveseat)], judgments: [:])
        #expect(ids(list) == ["a"])
    }

    @Test func sizePrefilterUsesTheLargerTolerance() {
        // Width tolerance: max(0.15, 0.22) = 0.22; depth: max(0.10, 0.095) = 0.10; height: max(0.10, 0.1275).
        let products = [
            Self.product("in", width: 2.41), Self.product("out", width: 2.43), Self.product("deep", depth: 1.06),
            Self.product("tall", height: 0.97),
        ]
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:])
        #expect(Set(ids(list)) == ["in", "tall"])
        #expect(list.hidden.sizeMismatch == 2)
    }

    @Test func closerSizeRanksHigher() {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil),
            products: [Self.product("far", width: 2.35), Self.product("near", width: 2.21)], judgments: [:])
        #expect(ids(list) == ["near", "far"])
        #expect(abs(list.candidates[0].sizeCloseness - (1 - 0.01 / 0.22) / 3 - 2.0 / 3) < 1e-9)
    }

    @Test func rugMatchesEitherWayRound() {
        let rug = PlacedItem(
            id: "rug-1", kind: .rug, name: "Rug", size: ItemSize(width: 3.1, depth: 2.2, height: 0.01),
            position: Vec2(x: 2, z: 2), yawDegrees: 0, placedBy: .user)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: rug, profile: nil),
            products: [Self.product("across", kind: .rug, width: 2.2, depth: 3.1, height: 0.01)], judgments: [:])
        #expect(list.candidates.first?.swapped == true)
        #expect(list.candidates.first?.orientedSize.width == 3.1)
        let piece = SuggestionMatcher.transientPiece(for: list.candidates[0], item: rug)
        #expect(piece.size == ItemSize(width: 3.1, depth: 2.2, height: 0.01))
    }

    @Test func offStyleHiddenUnlessShown() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("off", .off), Self.judged("typ", .typical)])
        let products = [Self.product("off"), Self.product("typ")]
        let hidden = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile()), products: products, judgments: judgments)
        #expect(ids(hidden) == ["typ"])
        #expect(hidden.hidden.offStyle == 1)
        let shown = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile(), showOffStyle: true), products: products,
            judgments: judgments)
        #expect(ids(shown) == ["typ", "off"])
    }

    @Test func typicalOutranksCompatibleAtTheSameSize() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("a", .compatible), Self.judged("b", .typical)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile()),
            products: [Self.product("a"), Self.product("b")], judgments: judgments)
        #expect(ids(list) == ["b", "a"])
    }

    @Test func sizeOutweighsStyle() {
        // Style is a weak signal (decision 870): a compatible sofa at the item's size beats a typical one at the edge.
        let judgments = Dictionary(uniqueKeysWithValues: [
            Self.judged("near", .compatible), Self.judged("edge", .typical),
        ])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile()),
            products: [Self.product("edge", width: 2.42, depth: 1.05, height: 0.97), Self.product("near")],
            judgments: judgments)
        #expect(ids(list) == ["near", "edge"])
    }

    @Test func noProfileStyleDoesNotRank() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("b", .typical)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil),
            products: [Self.product("a"), Self.product("b")], judgments: judgments)
        #expect(ids(list) == ["a", "b"])
        #expect(list.candidates.allSatisfy { $0.style == .noProfile })
    }

    @Test func lowHeightBiasBreaksTies() {
        let products = [Self.product("a-tall", height: 0.88), Self.product("b-low", height: 0.82)]
        // Equal closeness, 0.03 m off either way: by name, unless the profile leans low.
        let plain = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile()), products: products, judgments: [:])
        #expect(ids(plain) == ["a-tall", "b-low"])
        let low = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile(heightBias: .low)), products: products,
            judgments: [:])
        #expect(ids(low) == ["b-low", "a-tall"])
    }

    @Test func staleVerdictScoresFromMaterials() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("a", .typical, version: 1)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile(version: 2)), products: [Self.product("a")],
            judgments: judgments)
        #expect(list.candidates.first?.style == .fromMaterials(share: 2.0 / 3, shared: ["oak", "linen"]))
        let newProfile = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile(id: "made-up-new")), products: [Self.product("a")],
            judgments: judgments)
        #expect(newProfile.candidates.first?.style == .fromMaterials(share: 2.0 / 3, shared: ["oak", "linen"]))
    }

    @Test func dismissalHidesOnlyWhatTheQueryNames() {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, dismissed: ["a"]),
            products: [Self.product("a"), Self.product("b")], judgments: [:])
        #expect(ids(list) == ["b"])
        #expect(list.hidden.dismissed == 1)
    }

    @Test func ownedMakerRaises() {
        let owned = Piece(
            id: "harbor-sofa", name: "Harbor Sofa", maker: "Harbor & Pine", kind: .sofa,
            size: ItemSize(width: 2.2, depth: 0.95, height: 0.85), status: .owned)
        let considered = Piece(
            id: "other", name: "Other", maker: "Made-Up Maker", kind: .sofa,
            size: ItemSize(width: 2.2, depth: 0.95, height: 0.85), status: .considering)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, tastePieces: [owned, considered]),
            products: [Self.product("a"), Self.product("b", width: 2.25, maker: "HARBOR & PINE")], judgments: [:])
        #expect(ids(list) == ["b", "a"])
        #expect(list.candidates[0].tasteMatches == ["harbor-sofa"])
        #expect(list.candidates[1].tasteMatches.isEmpty)
    }

    @Test func budgetHidesDearerAndUnpriced() {
        let products = [
            Self.product("cheap", price: 900), Self.product("dear", price: 2100), Self.product("none", price: nil),
            Self.product("cad", price: 800, currency: "CAD"),
        ]
        let budget = Money(amount: 2000, currency: "USD")
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, budget: budget), products: products, judgments: [:])
        #expect(ids(list) == ["cheap"])
        #expect(list.hidden.overBudget == 1)
        #expect(list.hidden.unpriced == 2)
        let unpriced = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, budget: budget, includeUnpriced: true), products: products,
            judgments: [:])
        #expect(Set(ids(unpriced)) == ["cheap", "none", "cad"])
        let noBudget = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:])
        #expect(noBudget.candidates.count == 4)
    }

    @Test func heldOutAndUnknownSizeOnlyWhenAsked() {
        let products = [
            Self.product("unknown", width: nil, depth: nil), Self.product("held", width: 3.8, heldOut: true),
        ]
        let hidden = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:])
        #expect(hidden.candidates.isEmpty)
        #expect(hidden.hidden.sizeUnknown == 2)
        let shown = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, includeSizeUnknown: true), products: products,
            judgments: [:])
        #expect(shown.candidates.count == 2)
        #expect(shown.candidates.allSatisfy { $0.sizeCloseness == 0 })
    }

    @Test func weightsSumToOne() {
        let sum =
            SuggestionConstants.sizeWeight.value + SuggestionConstants.styleWeight.value
            + SuggestionConstants.tasteWeight.value
        #expect(abs(sum - 1) < 1e-12)
        #expect(SuggestionConstants.styleWeight.value < SuggestionConstants.sizeWeight.value)
        #expect(SuggestionConstants.all.allSatisfy { !$0.constant.imperial.isEmpty && !$0.constant.source.isEmpty })
    }
}
