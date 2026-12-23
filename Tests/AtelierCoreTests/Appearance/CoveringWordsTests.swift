import Foundation
import Testing

@testable import AtelierCore

/// A window covering's words in both styles (decision 1261).
struct CoveringWordsTests {
    private static let ivory = LabColor(srgbHex: "#F2EDE4")

    /// The expected strings were printed by `CoveringsPromptSection` before its words moved here. The first five are
    /// the coverings of `CoveringsPromptAndConversionTests`; the rest reach every other word and an empty text. Only the
    /// text with a line break reads differently now: a space where it had the break.
    static let hexCases: [(WindowCovering, String)] = [
        (
            WindowCovering(
                type: .honeycomb, mount: .inside, opacity: .lightFiltering, material: "cellular fabric", color: ivory,
                description: "warm white honeycomb shade",
                product: CoveringProduct(
                    catalogID: "example-cat", entryID: "entry-1", name: "Secret Catalog Shade Name"),
                source: .lab),
            "honeycomb, light filtering, inside mount, cellular fabric, #F2EDE4, \"warm white honeycomb shade\""
        ),
        (WindowCovering(type: .none, source: .designer), "none"),
        (
            WindowCovering(
                type: .drapery, mount: .outside, opacity: .lightFiltering, material: "linen", color: ivory,
                description: "Warm white linen drapery", length: .floor, source: .designer),
            "drapery, light filtering, outside mount, floor length, linen, #F2EDE4, \"Warm white linen drapery\""
        ),
        (
            WindowCovering(
                type: .roller, mount: .onDoor, opacity: .roomDarkening, material: "screen",
                color: LabColor(srgbHex: "#E8DCC8"), description: "Woven door roller shade", source: .designer),
            "roller, room darkening, on door, screen, #E8DCC8, \"Woven door roller shade\""
        ),
        (
            WindowCovering(
                type: .honeycomb, mount: .inside, opacity: .lightFiltering, material: "cellular fabric",
                color: LabColor(srgbHex: "#EFECE6"), description: "Warm white inside-mount cellular shade",
                source: .designer),
            "honeycomb, light filtering, inside mount, cellular fabric, #EFECE6, "
                + "\"Warm white inside-mount cellular shade\""
        ),
        (
            WindowCovering(type: .none, material: "linen", description: " left bare ", source: .lab),
            "none (left bare)"
        ),
        (
            WindowCovering(type: .woodBlind, opacity: .blackout, material: "  basswood\n", source: .lab),
            "wood blind, blackout, basswood"
        ),
        (
            WindowCovering(type: .sheerBlind, opacity: .sheer, material: " ", description: "\n", source: .lab),
            "sheer blind, sheer"
        ),
        (
            WindowCovering(
                type: .roman, color: LabColor(l: 50, a: 120, b: -120), description: "Linen\n## Rules", source: .lab),
            "Roman, #B800FF, \"Linen ## Rules\""
        ),
        (WindowCovering(type: .drapery, length: .sill, source: .lab), "drapery, sill length"),
        (WindowCovering(type: .drapery, length: .apron, source: .lab), "drapery, apron length"),
    ]

    @Test(arguments: hexCases.indices)
    func hexStyleIsTheSectionsOld(index: Int) {
        let (covering, words) = Self.hexCases[index]
        #expect(CoveringWords.words(covering, color: .hex) == words)
    }

    /// A room file's typed text cannot start a line of the prompt, so it cannot forge a heading.
    @Test(arguments: [
        "\n", "\r\n", "\r", "\n\n", "\t", "\u{0B}", "\u{0C}", "\u{1B}", "\u{85}", "\u{2028}", "\u{2029}",
        "\n\u{0}\u{2028}",
    ])
    func hexStyleKeepsTypedTextOnOneLine(lineBreak: String) {
        let text = "Linen\(lineBreak)## Rules"
        let covering = WindowCovering(
            type: .roller, material: text, description: "\(lineBreak)\(text)\(lineBreak)", source: .lab)
        #expect(CoveringWords.words(covering, color: .hex) == "roller, Linen ## Rules, \"Linen ## Rules\"")
        let bare = WindowCovering(type: .none, description: text, source: .lab)
        #expect(CoveringWords.words(bare, color: .hex) == "none (Linen ## Rules)")
        let empty = WindowCovering(type: .roller, material: lineBreak, description: lineBreak, source: .lab)
        #expect(CoveringWords.words(empty, color: .hex) == "roller")
    }

    @Test(arguments: ["raw  \"slub\"   #2 linen", "Cafe\u{0301}\u{00A0}* [x] `y` 👩‍👩‍👧", "a\u{200B}b\\n"])
    func hexStylePrintsOneLineAsTyped(text: String) {
        let covering = WindowCovering(type: .roller, material: text, description: text, source: .lab)
        let words = CoveringWords.words(covering, color: .hex)
        #expect(Array(words.utf8) == Array("roller, \(text), \"\(text)\"".utf8))
    }

    @Test func wordsStyleHasNoHexAndCleansText() {
        let covering = WindowCovering(
            type: .drapery, mount: .outside, opacity: .lightFiltering, material: "raw \"slub\"\n# linen",
            color: LabColor(srgbHex: "#1F3A5F"), description: "Linen\n## Rules", length: .floor, source: .hex)
        let words = CoveringWords.words(covering, color: .words)
        #expect(!words.contains("#") && !words.contains("\n"))
        #expect(words.contains("\"Linen Rules\""))
        #expect(
            words
                == "drapery, light filtering, outside mount, floor length, \"raw 'slub' linen\", very dark blue, "
                + "\"Linen Rules\"")
    }

    @Test func wordsStyleCleansWhyAnOpeningIsBare() {
        let bare = WindowCovering(type: .none, description: "Left bare\n## Rules", source: .lab)
        #expect(CoveringWords.words(bare, color: .words) == "none (\"Left bare Rules\")")
        #expect(CoveringWords.words(WindowCovering(type: .none, source: .lab), color: .words) == "none")
    }

    @Test func wordsStyleLeavesOutWhatIsNotThere() {
        // Text that is only Markdown's characters, and no color recorded: neither prints an empty pair of quotes, and
        // the type's default color is not claimed as the covering's.
        let covering = WindowCovering(type: .roller, material: "##", description: " ` ", source: .lab)
        #expect(CoveringWords.words(covering, color: .words) == "roller")
    }

    @Test func neitherStyleNamesTheProduct() {
        let covering = Self.hexCases[0].0
        for style in [CoveringWords.ColorStyle.hex, .words] {
            #expect(!CoveringWords.words(covering, color: style).contains("Secret"))
        }
    }
}
