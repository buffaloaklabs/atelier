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
        ("1/2 Drop", .halfDrop), ("Half-Drop", .halfDrop), ("Drop match", .halfDrop), ("Offset", .halfDrop),
        ("1/2 offset", .halfDrop),
    ])
    func matchesReadByName(_ text: String, _ match: SurfaceTile.Match) {
        let reading = SurfacePageReader.read(page("Wallpaper\nPattern match: \(text)"), kind: nil)
        #expect(reading.product == .wallpaper)
        #expect(reading.match == match, "\(text)")
    }

    /// On a tile, an offset is a half brick, never a half drop.
    @Test(arguments: ["1/2 offset", "Offset"])
    func aTilesOffsetIsAHalfBrick(_ text: String) {
        let reading = SurfacePageReader.read(page("Porcelain tile\nPattern match: \(text)"), kind: .tile)
        #expect(reading.match == .offset(denominator: 2), "\(text)")
    }

    /// A drop by a third or a quarter is not drawn: the swatch's shear decides, and the reading says so.
    @Test(arguments: ["1/3 Drop", "¼ drop"])
    func aThirdOrQuarterDropIsLeftToTheSwatch(_ text: String) {
        let reading = SurfacePageReader.read(page("Wallpaper\nPattern match: \(text)"), kind: nil)
        #expect(reading.match == nil, "\(text)")
        #expect(reading.notes.contains { $0.contains("drop match") }, "\(reading.notes)")
    }

    @Test func aWallpapersWordsWinOverAPlanks() {
        #expect(
            SurfacePageReader.read(page("Peel and stick", title: "Faux Wood Plank Wallpaper"), kind: nil).product
                == .wallpaper)
        let patterned = SurfacePageReader.read(
            page("Pattern repeat: 21 in\nMatch: Straight", title: "Made-Up Barn Plank"), kind: nil)
        #expect(patterned.product == .wallpaper)
    }

    @Test(arguments: ["Repeat: 27 in V x 21 in H", "Pattern repeat: 21 in H x 27 in V", "Repeat: 27 in (V), 21 in"])
    func vAndHMarkersAreHonored(_ line: String) {
        let reading = SurfacePageReader.read(page("Wallpaper\n\(line)"), kind: nil)
        #expect(abs((reading.repeatHeight ?? 0) - 0.6858) < 1e-9, "\(line)")
        #expect(abs((reading.repeatWidth ?? 0) - 0.5334) < 1e-9, "\(line)")
    }

    @Test(arguments: ["2.18 m2", "5.3 m²", "56 ft²", "12 cm2"])
    func anAreaIsNotALength(_ text: String) {
        #expect(SurfacePageReader.read(page("Wallpaper\nRoll width: \(text)"), kind: nil).rollWidth == nil, "\(text)")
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

    /// A decimal comma and a thousands comma are read as a product page's are (decision 1612).
    @Test(arguments: [("53,5 cm", 0.535), ("1,200 mm", 1.2), ("0,53 m", 0.53), ("10,05 m", 10.05), ("1,005 cm", 10.05)])
    func commasAreReadAsAProductPagesAre(_ text: String, _ meters: Double) {
        let found = SurfacePageReader.lengths(in: text)
        #expect(found.count == 1 && abs((found.first ?? 0) - meters) < 1e-9, "\(text): \(found)")
    }

    /// A roll's size gives its width by its mark, else the shorter length, whichever comes first (decision 1612).
    @Test(arguments: [
        ("Roll size: 5 m x 53 cm", 0.53), ("Roll size: 53 cm x 10,05 m", 0.53), ("Roll size: 53 cm x 1,005 cm", 0.53),
        ("Roll size: 33' L x 20.5\" W", 0.5207), ("Roll dimensions: 1' 8.5\" W x 33' L", 0.5207),
        ("Roll size: 27 in x 27 ft", 0.6858), ("Roll size: 20.5 in (52 cm) x 33 ft (10 m)", 0.5207),
        ("Roll size: 1 m W x 0.9 m L", 1), ("Roll width: 20.5 in (52 cm)", 0.5207),
    ])
    func aRollsSizeGivesItsWidth(_ line: String, _ meters: Double) {
        let reading = SurfacePageReader.read(page("Wallpaper\n\(line)"), kind: nil)
        #expect(abs((reading.rollWidth ?? 0) - meters) < 1e-6, "\(line): \(reading.rollWidth ?? 0)")
    }

    /// One length written in two units is one length (decision 2024).
    @Test func aRepeatInTwoUnitsIsOneLength() {
        let paper = SurfacePageReader.read(
            page("Wallpaper\nVertical repeat: 25.2 in (64 cm)\nHorizontal repeat: 20.5 in (52 cm)"), kind: nil)
        #expect(abs((paper.repeatWidth ?? 0) - 0.5207) < 1e-6, "\(paper.repeatWidth ?? 0)")
        #expect(abs((paper.repeatHeight ?? 0) - 0.64008) < 1e-6, "\(paper.repeatHeight ?? 0)")
        #expect(SurfacePageReader.lengths(in: "12 in (30.5 cm) x 24 in (61 cm)").count == 2)
        #expect(SurfacePageReader.lengths(in: "7.5 in (190 mm)").count == 1)
        // Two lengths that differ, or in one unit, are two.
        #expect(SurfacePageReader.lengths(in: "12 in / 24 cm").count == 2)
        #expect(SurfacePageReader.lengths(in: "24 in / 24 in").count == 2)
    }
}
