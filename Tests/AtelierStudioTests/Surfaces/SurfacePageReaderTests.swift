import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Reading a wallpaper's, a tile's or a plank floor's size from its page, with no model call (decision 1189).
struct SurfacePageReaderTests {
    private func read(_ name: String, kind: SurfaceKind? = nil) throws -> SurfacePageReading {
        SurfacePageReader.read(try ListingParserTests.page(name), kind: kind)
    }

    private func page(_ text: String, title: String = "Made-Up Sample") -> ProductPage {
        ProductPage(finalURL: "https://www.example.com/sample", title: title, visibleText: text)
    }

    @Test func readsAWallpapersRepeatMatchAndRollWidth() throws {
        let reading = try read("surface-wallpaper-half-drop")
        #expect(reading.product == .wallpaper)
        #expect(abs((reading.repeatHeight ?? 0) - 0.6858) < 1e-6)
        #expect(abs((reading.repeatWidth ?? 0) - 0.5334) < 1e-6)
        #expect(reading.match == .halfDrop)
        #expect(abs((reading.rollWidth ?? 0) - 0.5207) < 1e-6)
        #expect(reading.name == "Fernhollow Trellis Wallpaper")
        #expect(reading.page == "https://www.example.com/wallcoverings/fernhollow-trellis")
    }

    @Test func readsATilesFaceSize() throws {
        let reading = try read("surface-tile-floor", kind: .tile)
        #expect(reading.product == .tile)
        #expect(abs((reading.tileWidth ?? 0) - 0.3048) < 1e-6)
        #expect(abs((reading.tileHeight ?? 0) - 0.6096) < 1e-6)
        #expect(reading.repeatHeight == nil)
        #expect(reading.layoutNotDrawn == nil)
    }

    @Test func readsAPlanksFaceWidthAndNotItsOverallWidthOrCoverage() throws {
        let reading = try read("surface-plank-floor")
        #expect(reading.product == .plank)
        #expect(abs((reading.plankFaceWidth ?? 0) - 0.127) < 1e-6)
        #expect(reading.plankWidthsNamed.count == 1)
    }

    @Test func aMixedWidthPageIsNotCounted() throws {
        let reading = try read("surface-mixed-width", kind: .wood)
        #expect(reading.product == .plank)
        #expect(reading.plankFaceWidth == nil)
        #expect(reading.plankWidthsNamed.count == 3)
        #expect(!reading.notes.isEmpty)
    }

    @Test func herringboneIsNamed() throws {
        let reading = try read("surface-herringbone", kind: .wood)
        #expect(reading.product == .plank)
        #expect(reading.layoutNotDrawn == "herringbone")
        #expect(abs((reading.plankFaceWidth ?? 0) - 0.1016) < 1e-6)
    }

    /// Review Focus 3: a length in every unit a page writes reads to meters.
    @Test(arguments: [#"20.5""#, "20 1/2 in", "52.07 cm", "520.7 mm", "0.5207 m", "1 ft 8.5 in", "20½″", "1′ 8.5″"])
    func pageLengthsReadInEveryUnit(_ text: String) {
        let reading = SurfacePageReader.read(page("Wallpaper\nRoll width: \(text)"), kind: nil)
        #expect(abs((reading.rollWidth ?? 0) - 0.5207) <= 0.0005, "\(text)")
    }

    /// Review Focus 3: a repeat of 0, none or a random match is no repeat.
    @Test(arguments: [
        "Pattern repeat: 0", "Pattern repeat: 0 in", "Pattern repeat: none", "Pattern repeat: Random match",
    ])
    func aRandomOrZeroRepeatIsNoRepeat(_ line: String) {
        let reading = SurfacePageReader.read(page("Wallpaper\n\(line)\nRoll width: 27 in"), kind: nil)
        #expect(reading.repeatHeight == nil, "\(line)")
        #expect(reading.repeatWidth == nil, "\(line)")
        if line.contains("Random") { #expect(reading.match == .straight) }
    }

    @Test func aRandomMatchClearsTheRepeat() {
        let reading = SurfacePageReader.read(
            page("Wallpaper\nVertical repeat: 21 in\nMatch: Random match"), kind: nil)
        #expect(reading.match == .straight)
        #expect(reading.repeatHeight == nil)
    }

    @Test(arguments: [
        ("Half drop", SurfaceTile.Match.halfDrop), ("Straight match", .straight), ("Set match", .straight),
        ("Half brick", .offset(denominator: 2)), ("1/3 offset", .offset(denominator: 3)),
    ])
    func matchesReadByName(_ text: String, _ match: SurfaceTile.Match) {
        let reading = SurfacePageReader.read(page("Wallpaper\nPattern match: \(text)"), kind: nil)
        #expect(reading.match == match, "\(text)")
    }

    @Test(arguments: ["Engineered hardwood floor", "Made-up LVP flooring", "Wide oak plank"])
    func theKindAndWordsMakeAPlank(_ title: String) {
        #expect(SurfacePageReader.read(page("Made-up floor", title: title), kind: nil).product == .plank, "\(title)")
        #expect(SurfacePageReader.read(page("Made-up floor", title: "Made-Up Floor"), kind: .wood).product == .plank)
        #expect(SurfacePageReader.read(page("Made-up floor", title: "Made-Up Floor"), kind: nil).product == .unknown)
    }

    @Test func aJSONLDPropertyIsRead() {
        let ld = #"""
            {"@type": "Product", "name": "Made-Up Grid", "additionalProperty": [
              {"@type": "PropertyValue", "name": "Vertical Repeat", "value": 64, "unitCode": "CMT"},
              {"@type": "PropertyValue", "name": "Pattern Match", "value": "Straight"}]}
            """#
        let page = ProductPage(finalURL: "https://www.example.com/grid", title: "Made-Up Grid Wallpaper", jsonLD: [ld])
        let reading = SurfacePageReader.read(page, kind: nil)
        #expect(abs((reading.repeatHeight ?? 0) - 0.64) < 1e-9)
        #expect(reading.match == .straight)
    }
}
