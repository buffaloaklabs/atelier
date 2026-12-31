import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Matching a window covering against covering catalogs (decision 886).
struct CoveringMatchTests {
    static func catalog(_ entries: [CoveringCatalogEntry], id: String = "example") -> CoveringCatalog {
        CoveringCatalog(id: id, maker: "Example Shades Co.", title: "Example", entries: entries)
    }

    static func entry(
        _ id: String,
        name: String? = nil,
        type: CoveringType = .honeycomb,
        material: String? = nil,
        opacity: CoveringOpacity? = nil,
        color: LabColor? = nil,
        minWidth: Double? = nil,
        maxWidth: Double? = nil,
        maxHeight: Double? = nil
    ) -> CoveringCatalogEntry {
        CoveringCatalogEntry(
            id: id,
            name: name ?? "Example \(id)",
            type: type,
            material: material,
            opacity: opacity,
            color: color,
            minWidth: minWidth,
            maxWidth: maxWidth,
            maxHeight: maxHeight)
    }

    @Test func filtersByTypeAndOpacity() {
        let catalog = Self.catalog([
            Self.entry("hc-lf", type: .honeycomb, opacity: .lightFiltering, color: LabColor(l: 90, a: 0, b: 4)),
            Self.entry("hc-bo", type: .honeycomb, opacity: .blackout, color: LabColor(l: 90, a: 0, b: 4)),
            Self.entry("hc-nil", type: .honeycomb, opacity: nil, color: LabColor(l: 90, a: 0, b: 4)),
            Self.entry("rl-lf", type: .roller, opacity: .lightFiltering, color: LabColor(l: 90, a: 0, b: 4)),
        ])

        let withOpacity = WindowCovering(type: .honeycomb, opacity: .lightFiltering, source: .lab)
        #expect(CoveringMatcher.matches(for: withOpacity, in: [catalog]).map(\.entry.id) == ["hc-lf"])

        let withoutOpacity = WindowCovering(type: .honeycomb, opacity: nil, source: .lab)
        #expect(
            Set(CoveringMatcher.matches(for: withoutOpacity, in: [catalog]).map(\.entry.id))
                == ["hc-lf", "hc-bo", "hc-nil"])

        let noneCovering = WindowCovering(type: .none, source: .lab)
        #expect(CoveringMatcher.matches(for: noneCovering, in: [catalog]).isEmpty)
    }

    @Test func aProductOnlyAPersonPicksIsNoMatch() {
        var hidden = Self.entry("hidden", color: LabColor(l: 90, a: 0, b: 4))
        hidden.suggested = false
        let catalog = Self.catalog([hidden, Self.entry("shown", color: LabColor(l: 80, a: 0, b: 4))])
        let covering = WindowCovering(type: .honeycomb, color: LabColor(l: 90, a: 0, b: 4), source: .lab)
        #expect(CoveringMatcher.matches(for: covering, in: [catalog]).map(\.entry.id) == ["shown"])
    }

    @Test func honorsSizeLimitsAndOutsideMountAllowances() {
        let catalog = Self.catalog([
            Self.entry("narrow-max", type: .roller, minWidth: 0.50, maxWidth: 1.00, maxHeight: 1.50),
            Self.entry("wide-max", type: .roller, minWidth: 0.50, maxWidth: 1.20, maxHeight: 1.70),
            Self.entry("too-wide-min", type: .roller, minWidth: 1.10, maxWidth: 2.00, maxHeight: 2.00),
        ])
        let opening = Opening(
            id: "window-1", kind: .window, wallID: "wall-1", offset: 1.0, width: 0.95, sillHeight: 0.8, height: 1.45)

        // Inside mount: 0.95 m × 1.45 m fits both `narrow-max` and `wide-max`.
        let inside = WindowCovering(type: .roller, mount: .inside, source: .lab)
        #expect(
            Set(CoveringMatcher.matches(for: inside, opening: opening, in: [catalog]).map(\.entry.id))
                == ["narrow-max", "wide-max"])

        // Outside mount adds 6" (0.1524 m) to width -> 1.1024 m, and 4" (0.1016 m) to height -> 1.5516 m.
        // `narrow-max` is excluded on both width and height; `too-wide-min` now qualifies; `wide-max` still fits.
        let outside = WindowCovering(type: .roller, mount: .outside, source: .lab)
        #expect(
            Set(CoveringMatcher.matches(for: outside, opening: opening, in: [catalog]).map(\.entry.id))
                == ["wide-max", "too-wide-min"])

        // When opening dimensions are nil, size limits do not exclude entries.
        #expect(CoveringMatcher.matches(for: outside, in: [catalog]).count == 3)
    }

    @Test func ranksTopThreeByColorThenSharedMaterialWord() {
        let target = LabColor(l: 90, a: 0, b: 4)
        let catalog = Self.catalog([
            Self.entry("far", type: .drapery, material: "linen", color: LabColor(l: 60, a: 0, b: 4)),
            Self.entry("close-poly", type: .drapery, material: "polyester", color: LabColor(l: 89, a: 0, b: 4)),
            Self.entry(
                "tie-cotton", name: "Alpha Cotton", type: .drapery, material: "cotton",
                color: LabColor(l: 85, a: 0, b: 4)),
            Self.entry(
                "tie-linen", name: "Zulu Linen", type: .drapery, material: "Belgian linen",
                color: LabColor(l: 85, a: 0, b: 4)),
            Self.entry("no-color", type: .drapery, material: "linen", color: nil),
        ])

        let covering = WindowCovering(type: .drapery, material: "natural linen", color: target, source: .lab)
        let matches = CoveringMatcher.matches(for: covering, in: [catalog])
        // Top 3 only: closest color first, then `tie-linen` beats `tie-cotton` on shared "linen".
        #expect(matches.map(\.entry.id) == ["close-poly", "tie-linen", "tie-cotton"])
        #expect(matches[1].sharedMaterialWords == ["linen"])
        #expect(matches[2].sharedMaterialWords.isEmpty)
    }

    @Test func coveringWithNoColorRanksByMaterialOnly() {
        let catalog = Self.catalog([
            Self.entry(
                "no-match", name: "Alpha Poly", type: .roman, material: "polyester",
                color: LabColor(l: 90, a: 0, b: 4)),
            Self.entry(
                "one-word", name: "Zulu Linen", type: .roman, material: "linen", color: LabColor(l: 30, a: 10, b: 20)),
            Self.entry(
                "two-words", name: "Beta Woven Linen", type: .roman, material: "natural linen",
                color: LabColor(l: 20, a: 0, b: 0)),
        ])

        let covering = WindowCovering(type: .roman, material: "natural linen", color: nil, source: .lab)
        let matches = CoveringMatcher.matches(for: covering, in: [catalog])
        #expect(matches.map(\.entry.id) == ["two-words", "one-word", "no-match"])
        #expect(matches.allSatisfy { $0.colorDifference == nil })
        #expect(matches[0].differenceText == "matches linen, natural")
        #expect(matches[1].differenceText == "matches linen")
    }

    @Test func emptyCatalogReturnsNoMatches() {
        let empty = Self.catalog([])
        let covering = WindowCovering(type: .honeycomb, color: LabColor(l: 90, a: 0, b: 4), source: .lab)
        #expect(CoveringMatcher.matches(for: covering, in: []).isEmpty)
        #expect(CoveringMatcher.matches(for: covering, in: [empty]).isEmpty)
    }

    @Test func differenceWordsDescribeLightnessWarmthAndExactness() {
        let target = LabColor(l: 60, a: 8, b: 20)
        let covering = WindowCovering(type: .woodBlind, color: target, source: .lab)

        let aLittleDarker = Self.entry(
            "walnut", name: "Example Walnut", type: .woodBlind, color: LabColor(l: 55, a: 8, b: 20))
        let muchDarker = Self.entry("espresso", type: .woodBlind, color: LabColor(l: 45, a: 8, b: 20))
        let warmer = Self.entry("honey", type: .woodBlind, color: LabColor(l: 60, a: 8, b: 26))
        let coolerAndLighter = Self.entry("ash", type: .woodBlind, color: LabColor(l: 65, a: 8, b: 14))
        let exact = Self.entry("exact", type: .woodBlind, color: target)

        let catalog = Self.catalog([aLittleDarker, muchDarker, warmer, coolerAndLighter, exact])
        let matches = CoveringMatcher.matches(for: covering, in: [catalog], limit: 5)
        let byID = Dictionary(uniqueKeysWithValues: matches.map { ($0.entry.id, $0) })

        #expect(byID["exact"]?.differenceText == "same color")
        #expect(byID["walnut"]?.differenceText == "a little darker")
        #expect(byID["espresso"]?.differenceText == "darker")
        #expect(byID["honey"]?.differenceText == "warmer")
        #expect(byID["ash"]?.differenceText == "a little lighter, cooler")
        #expect(
            CoveringMatchText.line(for: byID["walnut"]!, isClosest: true)
                == "Closest: Example Walnut, a little darker")
    }

    @Test func matchesAgainstMadeUpFixtureCatalog() throws {
        let catalog = try CoveringCatalogFile.read(at: CoveringCatalogTests.fixtureFile)
        let covering = WindowCovering(
            type: .honeycomb, opacity: .lightFiltering, material: "linen", color: LabColor(l: 92, a: 0, b: 4),
            source: .lab)
        let matches = CoveringMatcher.matches(for: covering, in: [catalog])
        #expect(matches.map(\.entry.id) == ["hc-cloud-lf", "hc-oat-lf"])
        #expect(
            matches[0].product
                == CoveringProduct(catalogID: "made-up", entryID: "hc-cloud-lf", name: "Example Cellular Cloud"))
    }
}
