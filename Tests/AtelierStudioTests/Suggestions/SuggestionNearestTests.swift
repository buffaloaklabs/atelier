import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The nearest product of an item's kind that the size tolerances hid (decision 1223), over made-up products.
struct SuggestionNearestTests {
    private typealias Made = SuggestionMatcherTests

    @Test func theNearestOutsideToleranceIsTheClosest() throws {
        // The sofa is 2.2 m wide, its width tolerance 0.22 m: 2.25 m is within it, so it is listed, not nearest.
        let products = [
            Made.product("wide", width: 2.6), Made.product("wider", width: 2.9), Made.product("narrow", width: 1.4),
            Made.product("within", width: 2.25),
        ]
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: Made.sofa, profile: nil), products: products, judgments: [:]))
        #expect(nearest.product.id == "wide")
        #expect(nearest.sizeCloseness == 0)
        #expect(!nearest.swapped)
    }

    @Test func noneWhenNothingOfTheKindIsOutsideTheTolerances() {
        let products = [
            Made.product("within", width: 2.25), Made.product("chair", kind: .armchair, width: 0.8),
            Made.product("unknown", width: nil, depth: nil),
        ]
        #expect(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: Made.sofa, profile: nil), products: products, judgments: [:]) == nil)
    }

    @Test func aDismissedOrOffStyleProductIsNeverNearest() throws {
        let profile = Made.profile()
        let products = [
            Made.product("dismissed", width: 2.5), Made.product("off", width: 2.55),
            Made.product("next", width: 2.7),
        ]
        let judgments = Dictionary(uniqueKeysWithValues: [Made.judged("off", .off), Made.judged("next", .compatible)])
        let query = SuggestionQuery(item: Made.sofa, profile: profile, dismissed: ["dismissed"])
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(query, products: products, judgments: judgments))
        #expect(nearest.product.id == "next")
        #expect(nearest.style == .compatible)
        var shown = query
        shown.showOffStyle = true
        #expect(
            SuggestionMatcher.nearestOutsideTolerance(shown, products: products, judgments: judgments)?.product.id
                == "off")
    }

    /// The dismissed products that would be the nearest if they were shown again, nearest first (decision 2100).
    @Test func theDismissedNearestAreThoseNearerThanTheOneShown() {
        let products = [
            Made.product("far", width: 3), Made.product("near", width: 2.5), Made.product("next", width: 2.6),
            Made.product("shown", width: 2.7), Made.product("within", width: 2.25),
        ]
        func dismissed(_ ids: Set<String>) -> [String] {
            SuggestionMatcher.dismissedNearest(
                SuggestionQuery(item: Made.sofa, profile: nil, dismissed: ids), products: products, judgments: [:]
            ).map(\.product.id)
        }
        #expect(dismissed(["next", "near", "far", "within"]) == ["near", "next"])
        #expect(dismissed(["next", "near", "far", "shown"]) == ["near", "next", "shown", "far"])
        #expect(dismissed([]).isEmpty)
    }

    @Test func theBudgetStillFilters() throws {
        let products = [Made.product("dear", width: 2.5, price: 3000), Made.product("cheap", width: 2.7, price: 900)]
        let query = SuggestionQuery(item: Made.sofa, profile: nil, budget: Money(amount: 2000, currency: "USD"))
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(query, products: products, judgments: [:]))
        #expect(nearest.product.id == "cheap")
    }

    @Test func tiesGoByNameThenID() throws {
        let products = [Made.product("b", width: 2.6), Made.product("a", width: 1.8)]
        // 2.6 and 1.8 are both 0.4 m from 2.2 m.
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: Made.sofa, profile: nil), products: products, judgments: [:]))
        #expect(nearest.product.id == "a")
    }

    @Test func aRugIsMeasuredBothWays() throws {
        let rug = PlacedItem(
            id: "rug-1", kind: .rug, name: "Rug", size: ItemSize(width: 3.1, depth: 2.2, height: 0.01),
            position: Vec2(x: 2, z: 2), yawDegrees: 0, placedBy: .user)
        let product = Made.product("rug", kind: .rug, width: 2.2, depth: 3.8, height: nil)
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: rug, profile: nil), products: [product], judgments: [:]))
        #expect(nearest.swapped)
        #expect(nearest.orientedSize.width == 3.8)
    }

    @Test func aProductSoldInSeveralSizesIsMeasuredByItsNearestVariant() throws {
        // No size of the made-up rug is within the tolerances of a 3.3 × 2.0 m rug; 6′ × 9′ is nearest, its 9′ along
        // the item's width (2.74 m, 0.56 m short against a 0.33 m tolerance).
        let item = SuggestionSizeVariantTests.rugItem(width: 3.3, depth: 2.0)
        let products = SuggestionSizeVariantTests.rugs()
        #expect(
            SuggestionMatcher.candidates(SuggestionQuery(item: item, profile: nil), products: products, judgments: [:])
                .candidates.isEmpty)
        let nearest = try #require(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: item, profile: nil), products: products, judgments: [:]))
        #expect(nearest.sizeChoice?.variant.entry.itemID == "R-6-9")
        #expect(nearest.sizeChoice?.sizeCount == 5)
        #expect(nearest.product.pageURL.hasSuffix("size=R-6-9"))
        #expect(abs((nearest.orientedSize.width ?? 0) - 9 * Length.metersPerFoot) < 1e-6)
    }
}
