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

    /// Each kind is matched by the measurements it is chosen by (decision 2146).
    @Test(
        arguments: [
            (FurnitureKind.tableLamp, 0.35, nil, 0.6, true), (.tableLamp, 0.35, nil, nil, false),
            (.tableLamp, nil, nil, 0.6, false), (.floorLamp, nil, 0.4, 1.6, true), (.ceilingLight, 0.5, nil, 0.3, true),
            (.wallLamp, 0.2, nil, 0.3, true), (.mirror, 0.7, nil, 0.9, true), (.mirror, nil, 0.05, 0.9, false),
            (.wallArt, 0.7, nil, 0.9, true), (.wallArt, 0.7, nil, nil, false), (.plant, nil, nil, 1.5, true),
            (.plant, 0.5, nil, nil, false), (.sofa, 2.2, nil, 0.85, false), (.diningTable, 1.2, nil, 0.75, false),
            (.diningTable, 1.2, 1.2, nil, true), (.plant, 0.3, 0.3, nil, false), (.wallArt, 0.7, 0.05, nil, false),
        ] as [(FurnitureKind, Double?, Double?, Double?, Bool)])
    func theMeasurementsAKindIsChosenBy(
        kind: FurnitureKind, width: Double?, depth: Double?, height: Double?, isMatchable: Bool
    ) {
        var size = ProductSize(width: width, depth: depth, height: height, readFrom: .fields)
        #expect(size.isMatchable(as: kind) == isMatchable)
        size.heldOut = true
        #expect(!size.isMatchable(as: kind))
    }

    @Test func aLampIsMatchedByItsWidthAndHeight() throws {
        let lamp = PlacedItem(
            id: "table-lamp-1", kind: .tableLamp, name: "Lamp", size: ItemSize(width: 0.35, depth: 0.35, height: 0.6),
            position: Vec2(x: 1, z: 1), yawDegrees: 0, placedBy: .user)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: lamp, profile: nil),
            products: [
                Self.product("near", kind: .tableLamp, width: 0.36, depth: nil, height: 0.62),
                Self.product("tall", kind: .tableLamp, width: 0.36, depth: nil, height: 0.9),
                Self.product("one", kind: .tableLamp, width: 0.36, depth: nil, height: nil),
            ], judgments: [:])
        #expect(ids(list) == ["near"])
        #expect(list.hidden.sizeMismatch == 1)
        #expect(list.sizeUnknown.map(\.product.id) == ["one"])
        let candidate = try #require(list.candidates.first)
        #expect(SuggestionText.size(candidate).contains("?"))
        // A round shade is as deep as it is wide, whatever the item's depth.
        #expect(SuggestionMatcher.transientPiece(for: candidate, item: lamp).size.depth == 0.36)
    }

    @Test func aPlantIsMatchedByItsHeight() throws {
        let plant = PlacedItem(
            id: "plant-1", kind: .plant, name: "Plant", size: ItemSize(width: 0.5, depth: 0.5, height: 1.5),
            position: Vec2(x: 1, z: 1), yawDegrees: 0, placedBy: .user)
        var tree = Self.product("tree", kind: .plant)
        tree.size = ProductSize(width: nil, depth: nil, height: 1.524, readFrom: .fields)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: plant, profile: nil), products: [tree], judgments: [:])
        let candidate = try #require(list.candidates.first)
        #expect(SuggestionText.size(candidate) == "5\u{2032} 0\u{2033} tall")
        #expect(SuggestionText.difference(candidate, item: plant.size) == "1\u{2033} taller")
        #expect(SuggestionMatcher.transientPiece(for: candidate, item: plant).size.width == 0.5)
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

    /// With no profile, the pieces' closest profile ranks as the weak style term (decision 1067).
    @Test func piecesProfileRanksWithoutAProfile() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("b", .typical)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, piecesProfile: Self.profile()),
            products: [Self.product("a"), Self.product("b")], judgments: judgments)
        #expect(ids(list) == ["b", "a"])
        #expect(list.candidates.allSatisfy { $0.style == .noProfile })
    }

    @Test func piecesProfileHidesNothing() {
        let judgments = Dictionary(uniqueKeysWithValues: [Self.judged("off", .off), Self.judged("typ", .typical)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil, piecesProfile: Self.profile()),
            products: [Self.product("off"), Self.product("typ")], judgments: judgments)
        #expect(ids(list) == ["typ", "off"])
        #expect(list.hidden.offStyle == 0)
    }

    @Test func layoutsProfileWinsOverThePieces() {
        let judgments = Dictionary(uniqueKeysWithValues: [
            Self.judged("a", .typical, profile: "retro"), Self.judged("b", .typical),
        ])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: Self.profile(), piecesProfile: Self.profile(id: "retro")),
            products: [Self.product("a"), Self.product("b")], judgments: judgments)
        #expect(ids(list).first == "b")
    }

    @Test func sheetLineNamesThePiecesStyle() {
        #expect(
            SuggestionSheetText.piecesStyleLine(Self.profile())
                == "Ranked partly by Made-Up japandi, the style closest to your pieces.")
        #expect(SuggestionSheetText.piecesStyleLine(nil) == nil)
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

    /// Only what Not Interested alone hides is counted and listed as such: one of another size or over the budget would
    /// not come back with Show Again (decision 2100).
    @Test func theDismissedListedAreThoseNothingElseHides() {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(
                item: Self.sofa, profile: nil, budget: Money(amount: 2000, currency: "USD"),
                dismissed: ["hidden", "small", "dear", "unsized"]),
            products: [
                Self.product("hidden", price: 900), Self.product("small", width: 1, price: 900),
                Self.product("dear", price: 9000), Self.product("unsized", width: nil, depth: nil, price: 900),
                Self.product("listed", price: 900),
            ], judgments: [:])
        #expect(list.candidates.map(\.product.id) == ["listed"])
        #expect(list.dismissed.map(\.product.id) == ["hidden", "unsized"])
        #expect(list.hidden.dismissed == 2 && list.hidden.sizeMismatch == 1 && list.hidden.overBudget == 1)
        #expect(list.hidden.sizeUnknown == 0 && list.sizeUnknown.isEmpty)
        #expect(SuggestionText.hidden(list.hidden, includingDismissed: false) == "1 in another size, 1 over budget")
        #expect(SuggestionText.notInterested(list.dismissed.count) == "2 products hidden as Not Interested")
        #expect(SuggestionText.notInterested(1) == "1 product hidden as Not Interested")
        #expect(SuggestionText.notInterested(0) == nil)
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

    /// The pieces' makers and pages, read once for a query, match what reading them for each product does (decision 1978).
    @Test func aPieceRaisesByItsMakerOrItsPage() {
        func piece(_ id: String, maker: String?, url: String?) -> Piece {
            Piece(
                id: id, name: id, maker: maker, productURL: url, kind: .sofa,
                size: ItemSize(width: 2.2, depth: 0.95, height: 0.85), status: .owned)
        }
        let taste = SuggestionMatcher.TastePieces([
            piece("by-maker", maker: "Made-Up  MAKER", url: nil),
            piece("by-page", maker: "Another", url: "https://shop.example.com/a"),
            piece("neither", maker: nil, url: "https://shop.example.com/z"), piece("bare", maker: nil, url: nil),
        ])
        var product = Self.product("a")
        #expect(taste.matches(product) == ["by-maker"])
        product.identifiers = [ProductIdentifier.canonicalURL("https://shop.example.com/a")].compactMap { $0 }
        #expect(taste.matches(product) == ["by-maker", "by-page"])
        // A product with no maker matches no piece without one.
        product.makerKey = ""
        #expect(taste.matches(product) == ["by-page"])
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

    @Test func heldOutAndUnknownSizeAreListedApart() {
        let products = [
            Self.product("unknown", width: nil, depth: nil), Self.product("held", width: 3.8, heldOut: true),
            Self.product("sized"),
        ]
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:])
        #expect(ids(list) == ["sized"])
        #expect(Set(list.sizeUnknown.map(\.product.id)) == ["unknown", "held"])
        #expect(list.hidden.sizeUnknown == 2)
        #expect(list.sizeUnknown.allSatisfy { $0.sizeCloseness == 0 && $0.fit == nil })
    }

    /// The section passes every other filter, and ranks by style and taste (decision 980).
    @Test func sizeUnknownIsFilteredAndRankedByTheOtherTerms() {
        let profile = Self.profile()
        let products = [
            Self.product("plain", width: nil, depth: nil), Self.product("typical", width: nil, depth: nil),
            Self.product("off", width: nil, depth: nil), Self.product("dear", width: nil, depth: nil, price: 5000),
            Self.product("gone", width: nil, depth: nil),
        ]
        let judgments = Dictionary(
            uniqueKeysWithValues: [Self.judged("typical", .typical), Self.judged("off", .off)])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(
                item: Self.sofa, profile: profile, budget: Money(amount: 2000, currency: "USD"), dismissed: ["gone"]),
            products: products, judgments: judgments)
        #expect(list.sizeUnknown.map(\.product.id) == ["typical", "plain"])
        #expect(list.hidden.offStyle == 1 && list.hidden.overBudget == 1 && list.hidden.dismissed == 1)
        #expect(list.hidden.sizeUnknown == 2)
    }

    /// A size read from the page makes a product sized; the catalog's own size wins over it (decision 984).
    @Test func aPageSizeStandsInOnlyForAnUnknownSize() throws {
        let read = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ id: String, width: Double) -> PageSizeRecord {
            PageSizeRecord(
                source: "made-up", itemID: id, productID: id, width: width, depth: 0.95, height: nil,
                pageURL: "https://shop.example.com/\(id)", readAt: read)
        }
        let products = [
            Self.product("read", width: nil, depth: nil), Self.product("far", width: nil, depth: nil),
            Self.product("own", width: 2.25),
        ]
        let sizes = SuggestionPageSizes([
            record("read", width: 2.2), record("far", width: 3.0), record("own", width: 9),
        ])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:], pageSizes: sizes)
        #expect(Set(ids(list)) == ["read", "own"])
        #expect(list.hidden.sizeMismatch == 1)
        let fromPage = try #require(list.candidates.first { $0.product.id == "read" })
        #expect(fromPage.product.size?.readFrom == .page)
        #expect(fromPage.pageSize?.readAt == read)
        let utc = try #require(TimeZone(identifier: "UTC"))
        #expect(SuggestionText.pageSize(fromPage, timeZone: utc) == "Size read from its page Jan 15")
        let own = list.candidates.first { $0.product.id == "own" }
        #expect(own?.product.size?.width == 2.25 && own?.pageSize == nil)
    }

    /// A record stands only while the product's page is the one read (decision 989).
    @Test func aPageSizeLapsesWhenTheProductsPageChanges() {
        var product = Self.product("moved", width: nil, depth: nil)
        let sizes = SuggestionPageSizes([
            PageSizeRecord(
                source: "made-up", itemID: "moved", productID: "moved", width: 2.2, depth: 0.95, height: nil,
                pageURL: product.pageURL, readAt: Date())
        ])
        #expect(sizes.applied(to: product).record != nil)
        product.pageURL = "https://shop.example.com/another-page"
        #expect(sizes.applied(to: product).record == nil)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: [product], judgments: [:], pageSizes: sizes)
        #expect(list.candidates.isEmpty && list.sizeUnknown.first?.pageSize == nil)
    }

    @Test func aHeldOutPageSizeStaysUnknown() {
        let products = [Self.product("huge", width: nil, depth: nil)]
        let sizes = SuggestionPageSizes([
            PageSizeRecord(
                source: "made-up", itemID: "huge", productID: "huge", width: 12, depth: 0.95, height: nil,
                pageURL: "https://shop.example.com/huge", readAt: Date())
        ])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.sofa, profile: nil), products: products, judgments: [:], pageSizes: sizes)
        #expect(list.candidates.isEmpty)
        #expect(list.sizeUnknown.first?.product.size?.heldOut == true)
        #expect(SuggestionText.pageSize(list.sizeUnknown[0])?.hasPrefix("Read from its page") == true)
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
