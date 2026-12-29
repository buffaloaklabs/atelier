import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A suggestion in words (decision 871).
struct SuggestionTextTests {
    static func candidate(
        _ product: SuggestionProduct, style: SuggestionStyle = .typical, materials: [String] = ["oak", "linen"],
        taste: [String] = [], heightPosition: Double? = 0.2
    ) -> SuggestionCandidate {
        SuggestionCandidate(
            product: product,
            judgment: StyleJudgment(
                verdicts: [:], kind: .sofa, notFurniture: false, materials: materials, visualWeight: .light,
                legs: .exposed, ornament: .none, droppedMaterials: 0),
            sizeCloseness: 1, swapped: false, style: style, tasteMatches: taste, score: 1,
            heightPosition: heightPosition)
    }

    @Test func whyNamesStyleMaterialsAndLow() {
        let profile = SuggestionMatcherTests.profile(heightBias: .low)
        let candidate = Self.candidate(SuggestionMatcherTests.product("a"))
        #expect(SuggestionText.why(candidate, profile: profile) == "Typical of Made-Up japandi · oak, linen · low")
    }

    /// Under the owner's personal profile the words speak to the owner (decision 1496).
    @Test func thePersonalProfileIsYourTaste() throws {
        var profile = SuggestionMatcherTests.profile(heightBias: .low)
        profile.kind = .personal
        profile.title = "The owner's taste"
        for (style, words) in [
            (SuggestionStyle.typical, "Typical of your taste"), (.compatible, "Compatible with your taste"),
            (.off, "Off your taste"),
        ] {
            #expect(SuggestionText.style(style, profile: profile) == words)
        }
        let item = try #require(
            try FixtureCatalog().layout(room: "living-rect", variant: "good").items.first { $0.id == "sofa-1" })
        #expect(SuggestionSheetText.subtitle(item: item, profile: profile).hasSuffix("ranked for your taste"))
        let covering = WindowCovering(
            type: .drapery, material: "made-up felt", color: nil, source: .lab)
        #expect(
            CoveringStyleNote.evaluate(covering: covering, profile: profile).sentence
                == "Made-up felt is not one of your taste's materials")
    }

    @Test func whyNamesTheOwnedMaker() {
        let candidate = Self.candidate(
            SuggestionMatcherTests.product("a"), style: .compatible, materials: [], taste: ["harbor-sofa"])
        #expect(
            SuggestionText.why(candidate, profile: SuggestionMatcherTests.profile())
                == "Compatible with Made-Up japandi · same maker as harbor-sofa")
    }

    @Test func withoutAProfileStyleIsNotNamed() {
        let candidate = Self.candidate(SuggestionMatcherTests.product("a"), style: .noProfile, materials: [])
        #expect(SuggestionText.why(candidate, profile: nil) == "Matches by size")
    }

    /// Only a product of a known size, within the tolerances, is said to match by size (decision 1235).
    @Test func aProductThatDoesNotMatchBySizeIsNotSaidTo() {
        for product in [
            SuggestionMatcherTests.product("a", width: nil, depth: nil),
            SuggestionMatcherTests.product("a", heldOut: true),
        ] {
            let unknown = Self.candidate(product, style: .noProfile, materials: [])
            #expect(SuggestionText.why(unknown, profile: nil) == "Matches by kind")
        }
        let nearest = Self.candidate(SuggestionMatcherTests.product("a"), style: .noProfile, materials: [])
        #expect(SuggestionText.why(nearest, profile: nil, isNearest: true) == "Matches by kind")
    }

    @Test func differenceInInches() {
        let candidate = Self.candidate(SuggestionMatcherTests.product("a", width: 2.2508, depth: 0.92, height: 0.85))
        #expect(
            SuggestionText.difference(candidate, item: ItemSize(width: 2.2, depth: 0.95, height: 0.85))
                == "2″ wider, 1″ shallower")
        let same = Self.candidate(SuggestionMatcherTests.product("b"))
        #expect(SuggestionText.difference(same, item: ItemSize(width: 2.2, depth: 0.95, height: 0.85)) == "Same size")
    }

    @Test func sizeInFeetAndInches() {
        let candidate = Self.candidate(SuggestionMatcherTests.product("a", width: 2.1336, depth: 0.9652, height: nil))
        #expect(SuggestionText.size(candidate) == "7′ 0″ × 3′ 2″ × ?")
    }

    @Test func priceAndWhenSeen() {
        var product = SuggestionMatcherTests.product("a", price: 1899)
        product.prices[0].seenAt = Date(timeIntervalSince1970: 1_797_120_000)
        #expect(
            SuggestionText.price(product, timeZone: TimeZone(identifier: "UTC")!) == "$1,899.00, seen Dec 13")
        #expect(SuggestionText.price(SuggestionMatcherTests.product("b", price: nil)) == "No price")
    }

    @Test func emptyListSaysWhy() {
        var hidden = SuggestionHiddenCounts()
        #expect(
            SuggestionText.empty(hidden, kind: .sofa)
                == "Your catalogs have no sofas. Add a catalog in \(ProductPlanText.catalogsHint).")
        hidden.ofKind = 5
        hidden.sizeMismatch = 3
        hidden.overBudget = 2
        #expect(
            SuggestionText.empty(hidden, kind: .sofa)
                == "No sofa suggestions: of 5 in your catalogs, 3 in another size, 2 over budget.")
    }

    /// A rug too thin to have a height in half inches reads as its width and depth.
    @Test func aFlatSizeLeavesItsHeightOut() {
        #expect(SuggestionText.size(ItemSize(width: 2.4384, depth: 3.048, height: 0.005)) == "8′ 0″ × 10′ 0″")
        #expect(SuggestionText.size(ItemSize(width: 2.4384, depth: 3.048, height: 0.0127)) == "8′ 0″ × 10′ 0″ × 0′ ½″")
    }
}
