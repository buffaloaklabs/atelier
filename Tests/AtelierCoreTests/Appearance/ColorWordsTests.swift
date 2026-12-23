import Foundation
import Testing

@testable import AtelierCore

/// The words a color is described in, pinned on both sides of every band's edge (decision 1260).
struct ColorWordsTests {
    /// The color of lightness `l`, chroma `chroma` and hue `hue` in degrees.
    private static func color(l: Double, chroma: Double, hue: Double) -> LabColor {
        LabColor(l: l, a: chroma * cos(hue * .pi / 180), b: chroma * sin(hue * .pi / 180))
    }

    @Test(arguments: [
        (96.4, -0.2, 1.9, "near white"),
        (95, 0.5, 4, "near white, slightly warm"),
        (50, 0, 0, "medium gray"),
        (10, 0, 1, "near black"),
        (30, 10, 25, "dark brown"),
        (70, -10, 10, "light muted green"),
        (50, 10, -50, "medium vivid blue"),
        (80, 3, 12, "beige"),
        (89.9, 0, 0, "very light gray"),
        // Lightness.
        (14.99, 0, 0, "near black"), (15, 0, 0, "very dark gray"),
        (24.99, 0, 0, "very dark gray"), (25, 0, 0, "dark gray"),
        (44.99, 0, 0, "dark gray"), (45, 0, 0, "medium gray"),
        (64.99, 0, 0, "medium gray"), (65, 0, 0, "light gray"),
        (81.99, 0, 0, "light gray"), (82, 0, 0, "very light gray"),
        (89.99, 0, 0, "very light gray"), (90, 0, 0, "near white"),
        // Chroma.
        (50, 5.99, 0, "medium gray"), (50, 6, 0, "medium muted red"),
        (50, 14.99, 0, "medium muted red"), (50, 15, 0, "medium red"),
        (50, 34.99, 0, "medium red"), (50, 35, 0, "medium vivid red"),
        // From a lightness of 90 a color is near white up to a wider chroma, with a tint or without.
        (90, 6, 0, "near white"), (90, 9.99, 0, "near white"), (90, 10, 0, "very light muted red"),
        (90, 0, 9.99, "near white, slightly warm"), (90, 0, 10, "beige"),
        (90, 0, -9.99, "near white, slightly cool"), (90, 0, -10, "very light muted blue"),
        (89.99, 6, 0, "very light muted red"), (89.99, 0, 5.99, "very light gray, slightly warm"),
        (89.99, 0, 6, "beige"), (89.99, 0, -6, "very light muted blue"),
        // A neutral's tint.
        (50, 0, 1.99, "medium gray"), (50, 0, 2, "medium gray, slightly warm"),
        (50, 0, -1.99, "medium gray"), (50, 0, -2, "medium gray, slightly cool"),
        // Beige gives way to yellow at its chroma's edge.
        (80, 0, 19.99, "beige"), (80, 0, 20, "light yellow"),
    ])
    func wordsAtTheBandEdges(l: Double, a: Double, b: Double, words: String) {
        #expect(ColorWords.describe(LabColor(l: l, a: a, b: b)) == words)
    }

    @Test(arguments: [
        (25.0, "red", "orange"), (55, "orange", "yellow"), (100, "yellow", "green"), (160, "green", "teal"),
        (200, "teal", "blue"), (290, "blue", "purple"), (330, "purple", "pink"), (350, "pink", "red"),
    ])
    func hueWordsOnBothSidesOfEachEdge(edge: Double, below: String, above: String) {
        #expect(ColorWords.describe(Self.color(l: 60, chroma: 25, hue: edge - 0.01)) == "medium \(below)")
        #expect(ColorWords.describe(Self.color(l: 60, chroma: 25, hue: edge + 0.01)) == "medium \(above)")
    }

    @Test(arguments: [
        (30.0, "", ", slightly warm"), (120, ", slightly warm", ""),
        (180, "", ", slightly cool"), (300, ", slightly cool", ""),
    ])
    func tintsOnBothSidesOfEachEdge(edge: Double, below: String, above: String) {
        #expect(ColorWords.describe(Self.color(l: 50, chroma: 4, hue: edge - 0.01)) == "medium gray\(below)")
        #expect(ColorWords.describe(Self.color(l: 50, chroma: 4, hue: edge + 0.01)) == "medium gray\(above)")
    }

    @Test(arguments: [
        // Brown: below a lightness of 55, from orange to yellow.
        (54.99, 25.0, 40.0, "medium brown"), (55, 25, 40, "medium orange"),
        (30, 25, 24.99, "dark red"), (30, 25, 25.01, "dark brown"),
        (30, 25, 99.99, "dark brown"), (30, 25, 100.01, "dark green"),
        // Beige: from a lightness of 75, over the same hues.
        (74.99, 12, 70, "light muted yellow"), (75, 12, 70, "beige"),
        (80, 12, 24.99, "light muted red"), (80, 12, 25.01, "beige"),
        (80, 12, 99.99, "beige"), (80, 12, 100.01, "light muted green"),
    ])
    func brownAndBeigeAtTheirEdges(l: Double, chroma: Double, hue: Double, words: String) {
        #expect(ColorWords.describe(Self.color(l: l, chroma: chroma, hue: hue)) == words)
    }

    @Test(arguments: ["#F5EFE0", "#FFFFF0"])
    func aCreamyWhiteIsNearWhite(hex: String) throws {
        #expect(ColorWords.describe(try #require(LabColor(srgbHex: hex))) == "near white, slightly warm")
    }

    @Test func lrvIsTheComputedOne() {
        #expect(ColorWords.lrv(of: LabColor(l: 50, a: 0, b: 0)) == 18)
        #expect(ColorWords.lrv(of: LabColor(l: 100, a: 0, b: 0)) == 100)
        #expect(ColorWords.lrv(of: LabColor(l: 0, a: 0, b: 0)) == 0)
        // Lightness alone decides it.
        #expect(ColorWords.lrv(of: LabColor(l: 50, a: 40, b: -30)) == 18)
    }

    @Test func wordsHoldNoDigit() {
        var generator = SeededGenerator(seed: 1260)
        for _ in 0..<500 {
            let color = LabColor(
                l: Double.random(in: 0...100, using: &generator), a: Double.random(in: -128...128, using: &generator),
                b: Double.random(in: -128...128, using: &generator))
            let words = ColorWords.describe(color)
            #expect(!words.isEmpty && !words.contains(where: \.isNumber), "\(color): \(words)")
        }
    }
}
