import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Wall art's size read from its page (decision 1197): the framed or overall size first, a print's last, and none when
/// several sizes are listed and none is chosen.
struct ArtSizeReaderTests {
    private static let inch = 0.0254

    private static func listing(_ text: String, details: [String]? = nil) -> ProductListing {
        ProductListing(
            name: "Made-Up Study", productURL: "https://shop.example.com/made-up-study", visibleText: text,
            detailLines: details)
    }

    private static func fixture(_ name: String) throws -> ProductListing {
        ListingParser.parse(try ListingParserTests.page(name))
    }

    @Test func theFramedSizeWinsOverThePrintSize() throws {
        let reading = try #require(ArtSizeReader.read(try Self.fixture("wall-art-framed")))
        #expect(reading.label == .framed)
        #expect(abs(reading.width.value - 26 * Self.inch) < 1e-9)
        #expect(abs(reading.height.value - 38 * Self.inch) < 1e-9)
        #expect(reading.width.quote == "Framed size 26 x 38 in")
        #expect(reading.depth == nil)
        // The print's line first changes nothing.
        let swapped = try #require(ArtSizeReader.read(Self.listing("Print size 24 x 36 in\nFramed size 26 x 38 in")))
        #expect(swapped.label == .framed && abs(swapped.width.value - 26 * Self.inch) < 1e-9)
        // An overall size wins over a lettered one, and the label is read from a JSON-LD property's name too.
        let overall = try #require(
            ArtSizeReader.read(
                Self.listing("24\"W x 36\"H", details: ["Overall Dimensions: 25 x 37 in"])))
        #expect(overall.label == .overall && abs(overall.height.value - 37 * Self.inch) < 1e-9)
        var page = try ListingParserTests.page("wall-art-lettered")
        page.jsonLD = [
            #"{"@context": "https://schema.org/", "@type": "Product", "name": "Made-up Framed Print", "#
                + #""additionalProperty": [{"@type": "PropertyValue", "name": "Framed Size", "value": "26 x 38", "#
                + #""unitText": "in"}]}"#
        ]
        let property = try #require(ArtSizeReader.read(ListingParser.parse(page)))
        #expect(property.label == .framed && property.width.quote == "Framed Size: 26 x 38 in")
    }

    @Test(arguments: ["24 x 36 in", "24\" x 36\"", "61 x 91.4 cm", "24 in W x 36 in H"])
    func artSizesReadInEveryForm(_ text: String) throws {
        let reading = try #require(ArtSizeReader.read(Self.listing("Made-Up Study\n\(text)\nReady to hang.")))
        #expect(abs(reading.width.value - 0.6096) < 0.002)
        #expect(abs(reading.height.value - 0.9144) < 0.002)
        #expect(reading.width.quote == text)
    }

    @Test func aThirdNumberIsTheDepth() throws {
        let reading = try #require(ArtSizeReader.read(Self.listing("24 x 36 x 1.5 in")))
        #expect(abs(reading.width.value - 0.6096) < 1e-9 && abs(reading.height.value - 0.9144) < 1e-9)
        let depth = try #require(reading.depth)
        #expect(abs(depth.value - 0.0381) < 1e-9)
        #expect(reading.label == .unlabeled)
        // A labeled run of three, as a details list writes it.
        let framed = try #require(ArtSizeReader.read(Self.listing("Framed: 24 x 36 x 1.5 in\nPrint: 20 x 30 in")))
        #expect(framed.label == .framed && abs((framed.depth?.value ?? 0) - 0.0381) < 1e-9)
    }

    @Test func theLetteredFixtureIsRead() throws {
        let reading = try #require(ArtSizeReader.read(try Self.fixture("wall-art-lettered")))
        #expect(reading.label == .lettered)
        #expect(abs(reading.width.value - 24 * Self.inch) < 1e-9)
        #expect(abs(reading.height.value - 36 * Self.inch) < 1e-9)
        #expect(abs((reading.depth?.value ?? 0) - 1.5 * Self.inch) < 1e-9)
    }

    @Test func severalSizesWithNoneChosenGiveNone() throws {
        #expect(ArtSizeReader.read(try Self.fixture("wall-art-sizes")) == nil)
        // A product group's variants of several sizes, none chosen.
        var listing = Self.listing("")
        listing.variantSizes = [
            ListedVariantSize(width: 0.3048, depth: 0.03, height: 0.4064, name: "Small"),
            ListedVariantSize(width: 0.6096, depth: 0.03, height: 0.9144, name: "Large"),
        ]
        #expect(ArtSizeReader.read(listing) == nil)
    }

    @Test func theChosenVariantsSizeIsRead() throws {
        var listing = try Self.fixture("wall-art-sizes")
        listing.selection = ProductSelection(
            options: [SelectedOption(name: "Size", value: "Medium", role: .size)], handedness: nil, variantSKU: nil,
            variantURL: nil, sources: [.controls])
        let medium = try #require(ArtSizeReader.read(listing))
        #expect(abs(medium.width.value - 18 * Self.inch) < 1e-9 && abs(medium.height.value - 24 * Self.inch) < 1e-9)
        // A product group's variant chosen by its address: its width and height, never the depth for the height.
        var group = Self.listing("")
        group.variantSizes = [
            ListedVariantSize(
                width: 0.3048, depth: 0.03, height: 0.4064, name: "Small",
                url: "https://shop.example.com/made-up-study?size=small"),
            ListedVariantSize(
                width: 0.6096, depth: 0.03, height: 0.9144, name: "Large",
                url: "https://shop.example.com/made-up-study?size=large"),
        ]
        group.selection = ProductSelection(
            options: [], handedness: nil, variantSKU: nil,
            variantURL: "https://shop.example.com/made-up-study?size=large", sources: [.variant])
        let large = try #require(ArtSizeReader.read(group))
        #expect(abs(large.width.value - 0.6096) < 1e-9 && abs(large.height.value - 0.9144) < 1e-9)
        #expect(abs((large.depth?.value ?? 0) - 0.03) < 1e-9)
    }

    @Test func aPrintSizeAloneIsUsed() throws {
        let reading = try #require(ArtSizeReader.read(Self.listing("Print size: 16 x 20 in\nReady to hang.")))
        #expect(reading.label == .print)
        #expect(abs(reading.width.value - 16 * Self.inch) < 1e-9)
        // A page with no size gives none.
        #expect(ArtSizeReader.read(Self.listing("A made-up study.\nReady to hang.")) == nil)
    }

    /// A label followed by more words before its number: the print's size, an outer frame's, an overall size with the
    /// frame named after it, and a label alone on its line.
    @Test func aLabelWithMoreWordsIsRead() throws {
        let print = try #require(ArtSizeReader.read(Self.listing("Art Print Size: 24 x 36 in\nReady to hang.")))
        #expect(print.label == .print && abs(print.width.value - 24 * Self.inch) < 1e-9)
        #expect(print.width.quote == "Art Print Size: 24 x 36 in")
        let outer = try #require(
            ArtSizeReader.read(Self.listing("Art Print Size: 24 x 36 in\nOuter Frame: 26 x 38 in")))
        #expect(outer.label == .overall)
        #expect(abs(outer.width.value - 26 * Self.inch) < 1e-9 && abs(outer.height.value - 38 * Self.inch) < 1e-9)
        let overall = try #require(
            ArtSizeReader.read(Self.listing("Overall Size (Framed): 26 x 38 x 1.25 in\nArt Size: 24 x 36 in")))
        #expect(overall.label == .overall && abs(overall.height.value - 38 * Self.inch) < 1e-9)
        #expect(abs((overall.depth?.value ?? 0) - 1.25 * Self.inch) < 1e-9)
        // A frame named after a print's label makes it the framed size.
        let framed = try #require(
            ArtSizeReader.read(Self.listing("Print: 24 x 36 in\nArt Size (Framed): 26 x 38 in")))
        #expect(framed.label == .framed && abs(framed.width.value - 26 * Self.inch) < 1e-9)
        let alone = try #require(ArtSizeReader.read(Self.listing("Art Print Size:\n24 x 36 in")))
        #expect(alone.label == .print && abs(alone.height.value - 36 * Self.inch) < 1e-9)
        // Words after a label that give no size are not a size.
        #expect(ArtSizeReader.read(Self.listing("Print Finish: matte, 2 coats\nArt Paper: cotton rag")) == nil)
    }

    /// A chosen size's name matches a variant's whole name or a whole part of it, never a part of a longer name.
    @Test func aVariantsNameMatchesWhole() throws {
        func listing(_ names: [String], chosen: String) -> ProductListing {
            var listing = Self.listing("")
            listing.variantSizes = names.enumerated().map { index, name in
                let inches = Double(12 * (index + 1))
                return ListedVariantSize(
                    width: inches * Self.inch, depth: 0.03, height: inches * 1.5 * Self.inch, name: name)
            }
            listing.selection = ProductSelection(
                options: [SelectedOption(name: "Size", value: chosen, role: .size)], handedness: nil,
                variantSKU: nil, variantURL: nil, sources: [.controls])
            return listing
        }
        // "Extra Large" is listed first: "Large" still finds its own.
        let large = try #require(ArtSizeReader.read(listing(["Extra Large", "Large"], chosen: "Large")))
        #expect(abs(large.width.value - 24 * Self.inch) < 1e-9)
        let extra = try #require(ArtSizeReader.read(listing(["Extra Large", "Large"], chosen: "Extra Large")))
        #expect(abs(extra.width.value - 12 * Self.inch) < 1e-9)
        // A whole part of a name: "Large / Black" over "Extra Large / Black".
        let part = try #require(
            ArtSizeReader.read(listing(["Extra Large / Black", "Large / Black"], chosen: "Large")))
        #expect(abs(part.width.value - 24 * Self.inch) < 1e-9)
        // Whole words in a longer name, when one variant alone has them.
        let words = try #require(
            ArtSizeReader.read(listing(["Made-Up Study Small", "Made-Up Study Extra Large"], chosen: "Small")))
        #expect(abs(words.width.value - 12 * Self.inch) < 1e-9)
        // "Large" in two longer names is not a choice.
        #expect(
            ArtSizeReader.read(listing(["Made-Up Study Large", "Made-Up Study Extra Large"], chosen: "Large")) == nil)
    }

    @Test func theTypicalDepthIsTheMiddleOfWallArts() {
        let depth = FurnitureKind.wallArt.typicalSize.depth
        #expect(abs(ArtSizeReader.typicalDepth - (depth.lowerBound + depth.upperBound) / 2) < 1e-12)
        #expect(abs(ArtSizeReader.typicalDepth - 0.035) < 1e-12)
    }
}
