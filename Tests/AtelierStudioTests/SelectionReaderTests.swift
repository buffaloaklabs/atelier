import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The selection read from a page: the variant its address names, the selection line, the checked controls and the
/// address's options (decision 542).
struct SelectionReaderTests {
    static func sectional(finalURL: String? = nil) throws -> ProductPage {
        var page = try ListingParserTests.page("sectional-variants")
        if let finalURL { page.finalURL = finalURL }
        return page
    }

    @Test func theAddressesVariantIsTheSelectedOne() throws {
        let listing = ListingParser.parse(try Self.sectional())
        let selection = try #require(listing.selection)
        #expect(selection.handedness == .right)
        #expect(selection.variantSKU == "made-up-sectional-right-245-regular-g20")
        #expect(selection.variantURL == "https://www.example.com/products/made-up-sectional?variant=900008")
        #expect(selection.fabric?.value == "Made-Up Snow")
        #expect(selection.fabric?.name == "Pick your cover")
        #expect(selection.legs?.value == "Walnut")
        #expect(selection.sources == [.variant, .selectionLine, .controls, .address])
        #expect(listing.price?.value == Money(amount: 5213, currency: "USD"))
        // The SKU stays on the selection and is never an identifier (decision 553).
        #expect(!listing.identifiers.contains { if case .retailerID = $0 { true } else { false } })
        #expect(listing.notes.contains { $0.contains("read the one selected") })
        #expect(!listing.notes.contains { $0.contains("read the product they share") })
    }

    @Test func noVariantParameterFallsBackToTheSelectionLine() throws {
        let page = try Self.sectional(finalURL: "https://www.example.com/products/made-up-sectional")
        let listing = ListingParser.parse(page)
        let selection = try #require(listing.selection)
        #expect(selection.variantSKU == nil)
        #expect(selection.handedness == .right)
        #expect(selection.fabric?.value == "Made-Up Snow")
        #expect(!selection.sources.contains(.variant))
        #expect(listing.price?.value == Money(amount: 4613, currency: "USD"))  // the lowest
        #expect(!listing.identifiers.contains { if case .retailerID = $0 { true } else { false } })
        // No variant was matched, so the note does not claim one (decision 560).
        #expect(!listing.notes.contains { $0.contains("read the one selected") })
        #expect(listing.notes.contains { $0.contains("read the options shown") })
    }

    /// A variant the checked controls disagree with is dropped and said (decision 561): the address names a
    /// left-hand variant while the right hand is checked.
    @Test func aVariantUnlikeTheControlsIsDropped() throws {
        let page = try Self.sectional(finalURL: "https://www.example.com/products/made-up-sectional?variant=900004")
        let listing = ListingParser.parse(page)
        let selection = try #require(listing.selection)
        #expect(selection.variantSKU == nil && !selection.sources.contains(.variant))
        #expect(selection.handedness == .right)
        #expect(listing.notes.contains { $0.contains("unlike the options checked") })
    }

    /// A selection line keeps its options and drops numbers, prices and review counts (decision 562).
    @Test func theSelectionLineDropsNumbersPricesAndReviews() {
        let line = SelectionReader.selectionLine(
            titleBlock: "Made-Up Chair\nMade-Up Fern · Walnut · 4.8 out of 5 stars · 132 reviews · $899 · 2",
            visibleText: "", name: "Made-Up Chair")
        #expect(line == ["Made-Up Fern", "Walnut"])
    }

    /// A swatch is the fabric's by its whole name: "Made-Up Snow White" is not "Made-Up Snow" (decision 562).
    @Test func aSwatchIsMatchedByItsWholeName() throws {
        var page = try Self.sectional(finalURL: "https://www.example.com/products/made-up-sectional?variant=900008")
        page.images.append(
            ProductPage.PageImage(
                url: "https://img.example.com/swatches/made-up-snow-white.jpg", width: 728, height: 728,
                alt: "Made-Up Snow White", inControl: true))
        let swatches = ListingParser.parse(page).swatches ?? []
        #expect(swatches.map(\.lastPathComponent) == ["made-up-snow.jpg"])
    }

    /// A fabric code in the address never takes the fabric's role, and the variant's first plain value with no role,
    /// not a grade, is the fabric (decision 564).
    @Test func anAddressCodeIsNotTheFabric() throws {
        let page = try Self.sectional(
            finalURL: "https://www.example.com/products/made-up-sectional?variant=900008&colour=MU040")
        var plain = page
        plain.selectedControls = nil
        plain.titleBlockText = nil
        let selection = try #require(ListingParser.parse(plain).selection)
        #expect(selection.options.first { $0.value == "MU040" }?.role == .other)
        #expect(selection.fabric?.value == "Made-Up Snow")
        #expect(SelectionReader.isCode("MU040") && !SelectionReader.isCode("Made-Up Snow"))
    }

    /// The fabric's fallback skips a size or a kind of product, so "Queen" or "3-Seat Sofa" is never the fabric
    /// (decision 604).
    @Test(arguments: ["Queen", "Large", "3-Seat Sofa"])
    func aSizeIsNeverTheFabric(_ size: String) {
        #expect(!SelectionReader.mayBeFabric(size))
        #expect(SelectionReader.mayBeFabric("Made-Up Moss"))
        let page = ProductPage(
            finalURL: "https://shop.example.com/p/made-up-bed",
            jsonLD: [#"{"@type":"Product","name":"Made-Up Bed","offers":{"price":"900","priceCurrency":"USD"}}"#],
            visibleText: "Made-Up Bed\n\(size) · Made-Up Moss",
            titleBlockText: "Made-Up Bed\n\(size) · Made-Up Moss")
        let fabric = ListingParser.parse(page).selection?.fabric?.value
        #expect(fabric == nil || fabric == "Made-Up Moss")
        #expect(fabric != size)
    }

    @Test func unknownVariantIsNotGuessed() throws {
        let page = try Self.sectional(finalURL: "https://www.example.com/products/made-up-sectional?variant=999")
        let listing = ListingParser.parse(page)
        #expect(listing.selection?.variantSKU == nil)
        #expect(listing.price?.value == Money(amount: 4613, currency: "USD"))
    }

    @Test func stockTextDoesNotSetTheHand() {
        let page = ProductPage(
            finalURL: "https://shop.example.com/p/made-up-chair",
            jsonLD: [#"{"@type":"Product","name":"Made-Up Chair","offers":{"price":"300","priceCurrency":"USD"}}"#],
            visibleText: "Made-Up Chair\nOnly 2 left\nRight for small spaces",
            selectedControls: [ProductPage.SelectedControl(group: "Color", value: "Made-Up Moss")],
            titleBlockText: "Made-Up Chair\nOnly 2 left in stock\nRight for small spaces")
        let listing = ListingParser.parse(page)
        #expect(listing.selection?.fabric?.value == "Made-Up Moss")
        #expect(listing.selection?.handedness == nil)
    }

    @Test func controlsAloneMakeASelection() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("selection-controls-only"))
        let selection = try #require(listing.selection)
        #expect(selection.fabric?.value == "Made-Up Moss")
        #expect(selection.legs?.value == "Matte Black")
        #expect(selection.sources == [.controls])
        #expect(selection.handedness == nil)
    }

    @Test(arguments: [
        ("Pick your legs" as String?, "Walnut", OptionRole.legs), ("Leg finish", "Matte Black", .legs),
        ("Cover", "Made-Up Snow", .fabric), ("Fabric", "Made-Up Slate", .fabric),
        (nil, "Left Hand Facing Chaise", .configuration), ("Pick your arm height", "24.5\" (Regular)", .size),
        (nil, "Oak", .legs), (nil, "24.5\" (Regular)", .size), (nil, "White", .other), (nil, "Grade 20", .other),
    ])
    func rolesFromNamesAndValues(name: String?, value: String, role: OptionRole) {
        #expect(SelectionReader.role(name: name, value: value) == role)
    }

    @Test func theSelectionLineReadsOneLineOrSeveral() {
        #expect(
            SelectionReader.selectionLine(titleBlock: "Name\nA · B · C\n$5", visibleText: "", name: nil)
                == ["A", "B", "C"])
        #expect(
            SelectionReader.selectionLine(titleBlock: "Name\nA\n|\nB\n$5", visibleText: "", name: nil) == ["A", "B"])
        #expect(SelectionReader.selectionLine(titleBlock: nil, visibleText: "X\nName\nA / B", name: "Name").isEmpty)
        #expect(
            SelectionReader.selectionLine(titleBlock: nil, visibleText: "X\nName\nA\n/\nB", name: "Name") == ["A", "B"])
    }

    @Test func theAddressAloneIsNoSelection() throws {
        // `color=oak` on an older fixture names nothing the page spelled out.
        let listing = ListingParser.parse(try ListingParserTests.page("jsonld-product-3dmodel"))
        #expect(listing.selection == nil)
    }

    @Test(arguments: [
        "ar-links", "asin-detail-table", "jsonld-product-3dmodel", "malformed-jsonld", "microdata-gtin",
        "product-group", "script-rendered", "several-products", "visible-text-only",
    ])
    func pagesWithoutTheNewFieldsParseAsBefore(name: String) throws {
        let listing = ListingParser.parse(try ListingParserTests.page(name))
        #expect(listing.selection == nil)
        #expect(!listing.identifiers.contains { if case .retailerID(let r, _) = $0 { r != "amazon" } else { false } })
    }

    /// A size checked after the page loaded wins over the variant its address still names (decision 2023).
    @Test func aCheckedSizeOfAnotherVariantDropsTheAddresss() {
        func variant(_ size: String, _ number: Int, _ price: Int) -> String {
            """
            {"@type":"Product","name":"Made-Up Bed - \(size) / Oak",
             "url":"https://shop.example.com/products/made-up-bed?variant=\(number)",
             "offers":{"@type":"Offer","price":\(price),"priceCurrency":"USD"}}
            """
        }
        func listing(_ size: String) -> ProductListing {
            ListingParser.parse(
                ProductPage(
                    finalURL: "https://shop.example.com/products/made-up-bed?variant=301",
                    jsonLD: [
                        """
                        {"@type":"ProductGroup","name":"Made-Up Bed","hasVariant":[
                        \(variant("Queen", 301, 899)),\(variant("King", 302, 1099)),\(variant("Twin", 303, 599))]}
                        """
                    ], selectedControls: [ProductPage.SelectedControl(group: "Size", value: size)]))
        }
        let king = listing("King")
        #expect(king.notes.contains { $0.contains("unlike the options checked") })
        #expect(king.price?.value.amount == 599)
        #expect(king.selection?.options.map(\.value) == ["King"])
        let queen = listing("Queen")
        #expect(queen.price?.value.amount == 899)
        #expect(!queen.notes.contains { $0.contains("unlike the options checked") })
    }

    /// A tracking code and a currency in the address are no options (decision 2029).
    @Test func aTrackingCodeIsNoOption() {
        let listing = ListingParser.parse(
            ProductPage(
                finalURL: "https://shop.example.com/products/made-up-sofa?variant=202&srsltid=AfmBOorMadeUpCode"
                    + "&currency=USD&madeup=Spring&color=Oat",
                selectedControls: [ProductPage.SelectedControl(group: "Fabric", value: "Oat")]))
        #expect(listing.selection?.options.map(\.value) == ["Oat"])
    }
}
