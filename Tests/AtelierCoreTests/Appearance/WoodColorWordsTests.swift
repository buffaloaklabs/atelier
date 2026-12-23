import Foundation
import Testing

@testable import AtelierCore

/// The words a wood's color is described in (decision 1443). Every tone is made up.
struct WoodColorWordsTests {
    /// The color of lightness `l`, chroma `chroma` and hue `hue` in degrees.
    private static func color(l: Double, chroma: Double, hue: Double) -> LabColor {
        LabColor(l: l, a: chroma * cos(hue * .pi / 180), b: chroma * sin(hue * .pi / 180))
    }

    @Test(arguments: [
        ("pale maple", 84.0, 4.0, 18.0, "pale blond"),
        ("yellow pine", 80, 6, 32, "pale golden blond"),
        ("white oak", 74, 6, 22, "light blond"),
        ("pinkish beech", 72, 10, 18, "light blond"),
        ("mid oak", 62, 8, 28, "light warm brown"),
        ("Made-up Oak", 64, 7, 24, "light warm brown"),
        ("light oak", 64, 12, 32, "light golden brown"),
        ("honey oak", 62, 16, 40, "light golden brown"),
        ("teak", 52, 16, 34, "medium golden brown"),
        ("smoked oak", 46, 9, 20, "medium brown"),
        ("walnut", 38, 9, 17, "dark brown"),
        ("dark walnut", 28, 7, 11, "dark brown"),
        ("fumed oak", 36, 3, 7, "dark brown"),
        ("cherry", 44, 22, 26, "medium reddish brown"),
        ("mahogany", 32, 20, 17, "dark reddish brown"),
        ("padauk", 38, 30, 16, "dark reddish brown"),
        ("barn red stain", 30, 32, 24, "dark reddish brown"),
        ("gray-washed oak", 66, 2, 8, "light gray, slightly warm"),
        ("driftwood", 55, 3, 9, "medium gray, slightly warm"),
        ("whitewashed", 88, 2, 9, "near white, slightly warm"),
        ("wenge", 22, 5, 5, "very dark brown"),
        ("ebonized", 17, 1, 2, "near black"),
    ])
    func aToneReadsAsPeopleSayIt(tone: String, l: Double, a: Double, b: Double, words: String) {
        #expect(ColorWords.describeWood(LabColor(l: l, a: a, b: b)) == words, "\(tone)")
    }

    @Test(arguments: [
        // Lightness.
        (19.99, 12.0, 70.0, "very dark brown"), (24.99, 12, 70, "very dark brown"), (25, 12, 70, "dark brown"),
        (41.99, 12, 70, "dark brown"), (42, 12, 70, "medium brown"), (59.99, 12, 70, "medium brown"),
        (60, 12, 70, "light brown"), (69.99, 12, 70, "light brown"), (70, 12, 70, "light blond"),
        (79.99, 12, 70, "light blond"), (80, 12, 70, "pale blond"),
        // Near black.
        (19.99, 7.99, 70, "near black"), (19.99, 8.01, 70, "very dark brown"), (20, 7.99, 70, "very dark brown"),
        // Gray, up to a wider chroma from a medium lightness.
        (41.99, 5.99, 70, "dark gray, slightly warm"), (41.99, 6.01, 70, "dark brown"),
        (42, 9.99, 70, "dark gray, slightly warm"), (42, 10.01, 70, "medium brown"),
        (84.99, 9.99, 70, "very light gray, slightly warm"), (85, 9.99, 70, "near white, slightly warm"),
        (85, 10.01, 70, "pale blond"),
        // Warm and golden, neither said of a dark wood, nor warm of a blond one.
        (50, 23.99, 70, "medium brown"), (50, 24.01, 70, "medium warm brown"), (50, 31.99, 70, "medium warm brown"),
        (50, 32.01, 70, "medium golden brown"), (41.99, 32.01, 70, "dark brown"), (70, 31.99, 70, "light blond"),
        (70, 32.01, 70, "light golden blond"),
        // Reddish.
        (50, 17.99, 40, "medium brown"), (50, 18.01, 40, "medium reddish brown"),
        (50, 20, 54.99, "medium reddish brown"), (50, 20, 55.01, "medium brown"),
        // A strong red that `describe` calls red.
        (30, 45, 24.99, "dark vivid red"), (30, 45, 25.01, "dark reddish brown"),
        (30, 34.99, 23, "dark reddish brown"), (30, 35.01, 23, "dark vivid red"),
        // A strong red too light for wood.
        (54.99, 45, 40, "medium reddish brown"), (55, 45, 40, "medium vivid orange"),
        (60, 37.99, 40, "light reddish brown"), (60, 38.01, 40, "medium vivid orange"),
        (60, 45, 54.99, "medium vivid orange"), (60, 45, 55.01, "light golden brown"),
    ])
    func wordsAtTheBandEdges(l: Double, chroma: Double, hue: Double, words: String) {
        #expect(ColorWords.describeWood(Self.color(l: l, chroma: chroma, hue: hue)) == words)
    }

    /// A stain or paint no wood has keeps every other color's words.
    @Test(arguments: [
        (24.0, 1.0, -18.0, "very dark blue"), (80, 5, 70, "light vivid yellow"), (50, -20, 15, "medium green"),
        (60, 0, -8, "medium muted blue"), (60, 60, 40, "medium vivid orange"),
    ])
    func aColorNoWoodHasKeepsItsWords(l: Double, a: Double, b: Double, words: String) {
        let color = LabColor(l: l, a: a, b: b)
        #expect(ColorWords.describe(color) == words)
        #expect(ColorWords.describeWood(color) == words)
    }

    /// Burgundy, coral and salmon.
    @Test(arguments: [
        ("#800020", "dark vivid red"), ("#E07A5F", "medium vivid orange"), ("#E88F7D", "light vivid orange"),
    ])
    func aStrongRedKeepsItsWords(hex: String, words: String) throws {
        let color = try #require(LabColor(srgbHex: hex))
        #expect(ColorWords.describe(color) == words)
        #expect(ColorWords.describeWood(color) == words)
    }

    @Test func theHuesAndChromaOfWoodEndAtTheirEdges() {
        for (chroma, hue, isWood) in [
            (30.0, 19.99, false), (30, 20.01, true), (30, 99.99, true), (30, 100.01, false),
            (54.99, 70, true), (55.01, 70, false),
        ] {
            let color = Self.color(l: 60, chroma: chroma, hue: hue)
            #expect((ColorWords.describeWood(color) != ColorWords.describe(color)) == isWood, "\(chroma), \(hue)")
        }
    }

    /// From dark to light along a hue, no words come back once left, and no lightness word is darker than the last.
    @Test(arguments: [22.0, 24, 30, 40, 48, 62, 68, 74, 77], [4.0, 7, 9, 12, 18, 22, 28, 36, 45])
    func theWordsNeverJumpBack(hue: Double, chroma: Double) {
        let ranks = ["near black", "very dark", "dark", "medium", "light", "very light", "pale", "near white"]
        var seen: [String] = []
        var lastRank = 0
        for step in 0...850 {
            let words = ColorWords.describeWood(Self.color(l: 10 + Double(step) / 10, chroma: chroma, hue: hue))
            guard words != seen.last else { continue }
            #expect(!seen.contains(words), "\(words) came back after \(seen)")
            seen.append(words)
            let rank = ranks.lastIndex { words.hasPrefix($0) } ?? -1
            #expect(rank >= lastRank, "\(seen)")
            lastRank = rank
        }
        #expect(seen.count >= 5)
    }

    @Test func aWoodsColorIsNeverCalledYellowOrangeOrBeige() {
        var generator = SeededGenerator(seed: 1443)
        for _ in 0..<2000 {
            let lightness = Double.random(in: 0...100, using: &generator)
            let chroma = Double.random(in: 0..<55, using: &generator)
            let hue = Double.random(in: 20..<100, using: &generator)
            // The strong reds, which keep `describe`'s words.
            if (hue < 25 && chroma >= 35) || (hue < 55 && lightness >= 55 && chroma >= 38) { continue }
            let color = Self.color(l: lightness, chroma: chroma, hue: hue)
            let words = ColorWords.describeWood(color)
            #expect(!words.isEmpty && !words.contains(where: \.isNumber), "\(color): \(words)")
            // A gray and its tint are `describe`'s own words, "very light gray, slightly warm".
            let tone = words.split(separator: ",")[0]
            #expect(tone.split(separator: " ").count <= 4, "\(color): \(words)")
            for word in ["yellow", "orange", "beige", "muted", "vivid"] {
                #expect(!words.contains(word), "\(color): \(words)")
            }
        }
    }
}
