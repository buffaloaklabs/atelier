import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The size formats Read Size from Page met on real catalogs (decisions 1090 and 1091), over made-up pages that copy
/// only their form: a details list with the unit on its own line, a list of unlettered variant sizes, and labeled
/// lengths one to a line.
struct ListingSizeFormatsTests {
    static let inch = 0.0254

    @Test func aUnitOnTheNextLineIsTheRunsUnitAndTheLettersSayTheAxes() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("details-accordion"))
        let width = try #require(listing.dimensions.width)
        #expect(abs(width.value - 19.69 * Self.inch) < 1e-9)
        #expect(abs((listing.dimensions.height?.value ?? 0) - 21.65 * Self.inch) < 1e-9)
        #expect(abs((listing.dimensions.depth?.value ?? 0) - 15.75 * Self.inch) < 1e-9)
        #expect(width.quote == "W: 19.69 x H: 21.65 x D: 15.75 in")
        #expect(listing.footprints == nil)
    }

    @Test func labeledLinesAreOneRunAndPartsAreSkipped() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("shared-id-tabs"))
        #expect(abs((listing.dimensions.width?.value ?? 0) - 110.25 * Self.inch) < 1e-9)
        #expect(abs((listing.dimensions.depth?.value ?? 0) - 108 * Self.inch) < 1e-9)
        #expect(abs((listing.dimensions.height?.value ?? 0) - 28.5 * Self.inch) < 1e-9)
        #expect(listing.dimensions.width?.quote == "Height (in): 28½; Width (in): 110¼; Depth (in): 108")
    }

    @Test func aPartsBlockAloneGivesNoSize() {
        let text = "Seat Height (in): 18\nSeat Depth (in): 30\nArm Height (in): 24"
        #expect(ListingParser.visibleDimensions(text) == nil)
    }

    @Test func severalListedSizesWithNoneChosenGiveNone() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("size-list"))
        #expect(listing.footprints?.count == 2)
        #expect(listing.footprint == nil)
        // The lone thickness on each line is not read as a depth.
        #expect(listing.dimensions.width == nil && listing.dimensions.depth == nil)
        #expect(listing.notes.contains { $0.hasPrefix("The page lists 2 sizes") })
    }

    @Test func theOnlyListedSizeIsRead() throws {
        var page = try ListingParserTests.page("size-list")
        page.detailsText = "MADE-UP BRAIDED DOOR MAT (900002)\n30\" x 48\", 1\"D, 10 lbs."
        let listing = ListingParser.parse(page)
        let footprint = try #require(listing.footprint)
        #expect(abs(footprint.longer - 48 * Self.inch) < 1e-9 && abs(footprint.shorter - 30 * Self.inch) < 1e-9)
        #expect(listing.dimensions.width == nil)
    }

    @Test func theSelectedSizeChoosesAmongSeveral() throws {
        var page = try ListingParserTests.page("size-list")
        page.selectedControls = [ProductPage.SelectedControl(group: "Choose Size:", value: "30\" x 48\"")]
        let listing = ListingParser.parse(page)
        let footprint = try #require(listing.footprint)
        #expect(footprint.quote.hasPrefix("30\" x 48\""))
    }

    @Test func aRugTakesTheListedSizeAndOtherKindsDoNot() throws {
        var page = try ListingParserTests.page("size-list")
        page.detailsText = "24\" x 36\", 1\"D, 6 lbs."
        let listing = ListingParser.parse(page)
        let rug = SuggestionMatcherTests.product("mat", kind: .rug, width: nil, depth: nil)
        let record = try #require(
            SuggestionPageSizeReading.record(
                from: listing.dimensions, footprint: listing.footprint, product: rug, readAt: Date()))
        #expect(abs(record.width - 36 * Self.inch) < 1e-9 && abs(record.depth - 24 * Self.inch) < 1e-9)
        #expect(record.height == nil)
        let mirror = SuggestionMatcherTests.product("mirror", kind: .mirror, width: nil, depth: nil)
        #expect(
            SuggestionPageSizeReading.record(
                from: listing.dimensions, footprint: listing.footprint, product: mirror, readAt: Date()) == nil)
    }

    @Test func severalSizesSayWhyNoneWasRead() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("size-list"))
        guard case .failed(let hint, let reason) = SuggestionSizeRead.noSize(listing) else {
            Issue.record("Expected a failure")
            return
        }
        #expect(hint == "Several sizes on the page")
        #expect(reason.contains("2 sizes"))
        #expect(
            SuggestionSizeRead.noSize(ProductListing(productURL: "https://shop.example.com/x"))
                == SuggestionSizeRead.noSize)
    }

    @Test func aGroupWithOffersIsReadOverABareProductAndASlugIsNoMaker() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("group-and-bare-product"))
        #expect(listing.name == "Made-Up Harbor Corner Sectional")
        #expect(listing.price?.value == Money(amount: 9875, currency: "USD"))
        #expect(listing.maker == "Made-Up Modern")
        #expect(listing.notes.contains { $0.contains("2 variants") })
    }

    @Test func aSlugIsToldFromAName() {
        #expect(ListingParser.isSlug("brands-made-up-maker"))
        #expect(!ListingParser.isSlug("Made-Up Maker"))
        #expect(!ListingParser.isSlug("ls"))
        #expect(!ListingParser.isSlug("Made-Up-Maker"))
    }

    /// A part's or the package's complete line never stands for the product, before or after its own (decision 1611).
    @Test func aCompletePartLineIsNotTheProductsSize() throws {
        let own = "Overall: 84\"W x 38\"D"
        for part in [
            "Seat: 60\"W x 22\"D x 18\"H", "Seat dimensions: 60\"W x 22\"D x 18\"H",
            "Interior (W x D x H): 60\"W x 22\"D x 18\"H", "Package dimensions: 90\"W x 42\"D x 30\"H",
            "Seat (with cushion): 60\"W x 22\"D x 18\"H", "Box 1 of 2: 90\"W x 42\"D x 30\"H",
            "Seat cushions: 60\"W x 22\"D x 18\"H",
        ] {
            #expect(ListingParser.visibleDimensions(part) == nil, "\(part)")
            for text in ["\(own)\nOverall height: 34\"\n\(part)", "\(part)\n\(own)"] {
                let found = try #require(ListingParser.visibleDimensions(text), "\(text)")
                #expect(abs((found.width?.value ?? 0) - 84 * Self.inch) < 1e-9, "\(text)")
                #expect(abs((found.depth?.value ?? 0) - 38 * Self.inch) < 1e-9, "\(text)")
                #expect(found.height == nil)
            }
        }
        #expect(ListingParser.visibleDimensions("Package Width: 40 in\nPackage Depth: 30 in") == nil)
    }

    /// A line labeled as the product's own is taken over a longer one, unless the longer one agrees with it.
    @Test func theOverallLineIsPreferred() throws {
        let other = try #require(
            ListingParser.visibleDimensions("60\"W x 22\"D x 18\"H\nOverall: 84\"W x 38\"D"))
        #expect(abs((other.width?.value ?? 0) - 84 * Self.inch) < 1e-9 && other.height == nil)
        let same = try #require(
            ListingParser.visibleDimensions("Product: 84\"W x 38\"D\n84\"W x 38\"D x 34\"H"))
        #expect(abs((same.height?.value ?? 0) - 34 * Self.inch) < 1e-9)
    }

    /// A word for a part inside a product's name is not a part's label.
    @Test(arguments: [
        "Made-Up Arm Chair: 30\"W x 32\"D x 30\"H", "It has a deep seat, 30\"W x 32\"D x 30\"H",
        "Overall (with back cushions): 30\"W x 32\"D x 30\"H", "Dimensions (with cushions): 30\"W x 32\"D x 30\"H",
        "Dimensions with legs: 30\"W x 32\"D x 30\"H", "Product dimensions (including legs): 30\"W x 32\"D x 30\"H",
        "Width (with arms): 30\"\nDepth (with back cushions): 32\"",
        "Made-Up Floating Shelf: 30\"W x 8\"D x 2\"H",
    ])
    func aProductNamedWithAPartsWordIsRead(_ line: String) throws {
        let found = try #require(ListingParser.visibleDimensions(line))
        #expect(abs((found.width?.value ?? 0) - 30 * Self.inch) < 1e-9)
    }

    /// A label that gives its axes' order names the lengths after it (decision 1859).
    @Test func aLabelsOrderNamesTheLengths() {
        let read = ProductDimensions.overall("Display Dimensions without Stand (WxHxD): 56.7\" x 32.5\" x 1.0\"")
        #expect(read.width.map { ($0 * 1000).rounded() } == 1440)
        #expect(read.height.map { ($0 * 1000).rounded() } == 826)
        #expect(read.depth.map { ($0 * 1000).rounded() } == 25)
        let metric = ProductDimensions.overall("Size (W x D x H): 200 x 90 x 75 cm")
        #expect(metric.width == 2 && metric.depth == 0.9 && metric.height == 0.75)
        // Lettered lengths keep their own letters, and a range or a missing unit is not read.
        let lettered = ProductDimensions.overall("Dimensions (W x D x H): 30\"D x 60\"W x 34\"H")
        #expect(lettered.width.map { ($0 * 1000).rounded() } == 1524)
        for line in ["With Stand (WxHxD): 56.7\" x 34 / 35.8\" x 10.4\"", "Size (WxHxD): 56 x 32 x 1"] {
            #expect(ListingParser.visibleDimensions(line) == nil, "\(line)")
        }
        #expect(ListingParser.visibleDimensions("Packaging Dimensions (WxHxD): 63\" x 38\" x 7\"") == nil)
    }

    private static func listing(_ text: String, size: String?) -> ProductListing {
        ListingParser.parse(
            ProductPage(
                finalURL: "https://shop.example.com/products/made-up-bed", visibleText: text,
                selectedControls: size.map { [ProductPage.SelectedControl(group: "Size", value: $0)] }))
    }

    private static func width(_ listing: ProductListing) -> Double? {
        listing.dimensions.width.map { ($0.value / inch * 100).rounded() / 100 }
    }

    static let beds =
        "Queen: 65\"W x 85\"D x 48\"H\nKing: 81\"W x 85\"D x 48\"H\nCalifornia King: 77\"W x 89\"D x 48\"H"

    /// Of several named sizes, the chosen one's is read (decision 2022).
    @Test(
        arguments: [
            ("King", 81), ("Queen", 65), ("Cal King", 77), ("King Size - $1,299", 81), (nil, 65),
        ] as [(String?, Double)])
    func theChosenSizesRunIsRead(_ size: String?, _ expected: Double) {
        #expect(Self.width(Self.listing(Self.beds, size: size)) == expected)
    }

    @Test func aHeadingOrALengthNamesTheChosenSize() {
        let headed = "Queen\n65\"W x 85\"D x 48\"H\nKing\n81\"W x 85\"D x 48\"H"
        #expect(Self.width(Self.listing(headed, size: "King")) == 81)
        let sofas = "72\" Sofa: 72\"W x 38\"D x 34\"H\n84\" Sofa: 84\"W x 38\"D x 34\"H"
        #expect(Self.width(Self.listing(sofas, size: "84\"")) == 84)
    }

    /// A chosen size the page's list leaves out gives none of the others (decision 2022).
    @Test func aChosenSizeNotListedGivesNone() {
        let listing = Self.listing(Self.beds, size: "Twin")
        #expect(listing.dimensions.width == nil)
        #expect(listing.notes.contains { $0.contains("none of them is the one chosen on it, Twin") })
        // One size under no name is still the page's.
        #expect(Self.width(Self.listing("Overall: 81\"W x 85\"D x 48\"H", size: "Twin")) == 81)
    }

    static let rugs = "4' x 6'\n5'3\" x 7'7\"\n7'10\" x 10'\n8' Round"

    /// A list in feet and inches gives all its sizes (decision 2025).
    @Test func aRugListInFeetAndInchesGivesEverySize() throws {
        let none = Self.listing(Self.rugs, size: nil)
        #expect(none.footprints?.count == 4)
        #expect(none.footprint == nil)
        #expect(none.notes.contains { $0.hasPrefix("The page lists 4 sizes") })
        let chosen = try #require(Self.listing(Self.rugs, size: "5'3\" x 7'7\"").footprint)
        #expect(abs(chosen.shorter - 63 * Self.inch) < 1e-6 && abs(chosen.longer - 91 * Self.inch) < 1e-6)
        // The chosen size is read though the page lists only another.
        let other = try #require(Self.listing("4' x 6'", size: "5'3\" x 7'7\"").footprint)
        #expect(abs(other.longer - 91 * Self.inch) < 1e-6)
        #expect(Self.listing("8' x 10' Rug Pad\nFits rooms 9'6\" x 12' and up", size: nil).footprints == nil)
    }
}
