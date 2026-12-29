import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `ListingParser` over the made-up pages' `ProductPage`s, written by hand from `Fixtures/listings/*.html` as the
/// loader's script reads them, so the parser is tested without WebKit (decision 434).
struct ListingParserTests {
    static func page(_ name: String) throws -> ProductPage {
        let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
        return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
    }

    @Test func aStatedSwatchSizeIsRead() throws {
        let inches = try #require(ListingParser.swatchMeters("Free swatches\nSwatch size: 4\" x 4\"\nShips in 3 days"))
        #expect(abs(inches - 0.1016) < 1e-9)
        let centimeters = try #require(ListingParser.swatchMeters("Our swatches measure 10 x 10 cm"))
        #expect(abs(centimeters - 0.10) < 1e-9)
        #expect(ListingParser.swatchMeters("Order a free swatch today") == nil)
        #expect(ListingParser.swatchMeters("Overall: 84\" W x 38\" D") == nil)
    }

    @Test func jsonLDProductAnd3DModel() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("jsonld-product-3dmodel"))
        #expect(listing.name == "Made-Up Lounge Chair")
        #expect(listing.maker == "Harbor & Pine")
        #expect(listing.identifiers.map(\.key).contains("mpn:harborpine:HP1234A"))
        #expect(listing.identifiers.last?.key == "url:https://shop.example.com/p/made-up-lounge-chair")
        let width = try #require(listing.dimensions.width)
        #expect(abs(width.value - 0.460375) < 1e-6)
        #expect(width.quote == "18 1/8\"")
        #expect(listing.dimensions.size != nil)
        #expect(listing.price?.value == Money(amount: 80, currency: "USD"))
        #expect(listing.price?.value.words == "$80.00")
        #expect(listing.pageModels.count == 3)
        #expect(listing.pageModels.allSatisfy { $0.format == .glb && $0.source == .jsonLD3DModel })
        #expect(listing.pageModels.first?.url == "https://models.example.com/made-up-chair/lod1.glb")
        #expect(
            listing.photos.prefix(4).map(\.absoluteString)
                == (1...4).map { "https://images.example.com/made-up-lounge-chair/\($0).jpg" })
        #expect(listing.photos.count == 5)
        #expect(listing.productURL == "https://shop.example.com/p/made-up-lounge-chair/")
    }

    @Test func visibleTextDimensionsAreReadByLetter() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("visible-text-only"))
        #expect(listing.name == nil)
        let width = try #require(listing.dimensions.width)
        let depth = try #require(listing.dimensions.depth)
        let height = try #require(listing.dimensions.height)
        #expect(abs(width.value - 1.67132) < 1e-6)
        #expect(abs(depth.value - 0.82042) < 1e-6)
        #expect(abs(height.value - 0.82042) < 1e-6)
        #expect(width.quote.contains("32.3'' H X 65.8'' W X 32.3'' D"))
        #expect(
            listing.photos.map(\.absoluteString) == [
                "https://img.example.com/sofa/a-1600.jpg", "https://img.example.com/sofa/b-1600.jpg",
            ])
        #expect(listing.pageModels.isEmpty)
        #expect(listing.notes.contains("The page has no 3D model."))
        #expect(
            listing.identifiers.map(\.key)
                == ["url:https://www.example.com/furniture/pdp/northwind-home-made-up-sleeper-sofa-nwh1001.html"])
    }

    @Test func asinFromURLAndTable() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("asin-detail-table"))
        let keys = listing.identifiers.map(\.key)
        #expect(keys.contains("asin:B0TESTASIN"))
        #expect(!keys.contains { $0.hasPrefix("gtin:") })
        #expect(listing.dimensions.width.map { abs($0.value - 0.508) < 1e-6 } == true)
        #expect(listing.dimensions.height.map { abs($0.value - 0.4572) < 1e-6 } == true)
    }

    @Test func arLinksPreferUSDZ() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("ar-links"))
        #expect(
            listing.pageModels == [
                PageModelLink(
                    url: "https://models.example.com/made-up-daybed/sofa.usdz", format: .usdz, source: .arLink),
                PageModelLink(
                    url: "https://models.example.com/made-up-daybed/sofa-viewer.usdz", format: .usdz,
                    source: .modelViewer),
                PageModelLink(
                    url: "https://models.example.com/made-up-daybed/sofa.glb", format: .glb, source: .modelViewer),
            ])
    }

    @Test func microdataGTIN() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("microdata-gtin"))
        #expect(listing.name == "Made-Up Side Table")
        #expect(listing.maker == "Larkspur Supply")
        #expect(listing.identifiers.first?.key == "gtin:02001234567893")
        #expect(listing.price?.value == Money(amount: 149, currency: "USD"))
        #expect(listing.dimensions.size.map { abs($0.height - 0.6096) < 1e-6 } == true)
    }

    @Test func picksThePagesOwnProduct() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("several-products"))
        #expect(listing.name == "Made-Up Dining Chair")
        #expect(listing.maker == "Northwind Home")
        #expect(listing.price?.value == Money(amount: 220, currency: "USD"))
        #expect(listing.dimensions.width?.quote == "19\"")
        #expect(listing.dimensions.height?.quote == "33\"")
        let keys = listing.identifiers.map(\.key)
        #expect(keys.contains("mpn:northwindhome:NWH2002"))
        #expect(!keys.contains { $0.hasPrefix("gtin:") || $0.contains("OM9") })
        #expect(listing.photos.map(\.absoluteString) == ["https://images.example.com/made-up-dining-chair/1.jpg"])
    }

    @Test func malformedBlockIsNotedAndSkipped() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("malformed-jsonld"))
        #expect(listing.notes.contains("A JSON-LD block on the page did not parse and was skipped."))
        #expect(listing.name == "Made-Up Bookcase")
        #expect(listing.dimensions.width?.value == 0.9)
        #expect(listing.dimensions.height?.value == 1.8)
        #expect(listing.dimensions.width?.quote == "90 CMT")
        #expect(listing.price?.value == Money(amount: 249, currency: "EUR"))
    }

    @Test func scriptRenderedRecordIsRead() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("script-rendered"))
        #expect(listing.name == "Made-Up Floor Lamp")
        #expect(listing.dimensions.height?.quote == "64\"")
        #expect(listing.dimensions.width.map { abs($0.value - 0.3556) < 1e-6 } == true)
    }

    @Test func blockedPageYieldsNoProduct() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("blocked"))
        #expect(listing.name == nil)
        #expect(listing.notes.contains("No product record was found on the page."))
        #expect(listing.photos.isEmpty)
    }

    // MARK: Lazy photos, photos' texts and swatches (decision 542)

    @Test func lazyPhotosWithADeclaredWidthAreKept() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("sectional-variants"))
        #expect(listing.photos.count > 4)
        let lazy = try #require(listing.photos.first { $0.lastPathComponent.contains("slate-left-lazy") })
        #expect(listing.photoTexts?[lazy.absoluteString]?.contains("Left Hand Facing Chaise") == true)
        let room = try #require(listing.photos.first { $0.lastPathComponent == "slate-room.jpg" })
        #expect(
            listing.photoTexts?[room.absoluteString]
                == "A living room | Shown in Made-Up Slate with oak legs | slate-room.jpg")
    }

    @Test func photosNamingTheSelectedHandComeFirstAmongTheLargeImages() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("sectional-variants"))
        let large = listing.photos.filter {
            $0.path.hasPrefix("/made-up-sectional/") && !$0.lastPathComponent.hasPrefix("og")
        }
        #expect(large.prefix(2).map(\.lastPathComponent) == ["ash-right-lazy.jpg", "ash-right-side-lazy.jpg"])
    }

    @Test func theSwatchIsFoundByTheFabricsName() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("sectional-variants"))
        #expect(listing.swatches == [URL(string: "https://img.example.com/swatches/made-up-snow.jpg")!])
        #expect(!listing.photos.contains { $0.path.hasPrefix("/swatches/") })
    }

    @Test func tinyImagesAreStillDropped() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("sectional-variants"))
        #expect(!listing.photos.contains { $0.lastPathComponent == "thumb-right.jpg" })
    }

    @Test func aListingWithoutASelectionHasNoSwatches() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("jsonld-product-3dmodel"))
        #expect(listing.swatches == nil)
    }

    /// A model the page's viewer downloaded once its button was clicked is a page model, with the query kept for the
    /// download, and the `blob:` address the viewer was given is not (decision 800).
    @Test func aModelLoadedByTheViewerIsAPageModel() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("viewer-button"))
        #expect(
            listing.pageModels == [
                PageModelLink(
                    url: "https://models.example.com/jobs/made-up-stool/packaging/mesh.glb?version=1", format: .glb,
                    source: .loadedByPage)
            ])
        #expect(!listing.notes.contains(ListingNotes.noPageModel))
        #expect(
            listing.notes.contains(
                "The page showed its model only once its \"See in 3D\" button was clicked; Drawing Room clicked it."))
    }

    /// Only the formats the preparer takes are kept of the files the page downloaded, and a click that brought no model
    /// says so (decision 800).
    @Test func aClickThatBroughtNoModelSaysSo() throws {
        var page = try ListingParserTests.page("viewer-button")
        page.loadedModels = [
            "https://models.example.com/made-up/stool.gltf", "https://models.example.com/made-up/a.reality",
        ]
        let listing = ListingParser.parse(page)
        #expect(listing.pageModels.isEmpty)
        #expect(listing.notes.contains("Drawing Room clicked the page's \"See in 3D\" button and no model arrived."))
        #expect(listing.notes.contains(ListingNotes.noPageModel))
    }

    /// A Cylindo viewer's AR model is the page's model: a USDZ and then a GLB at Cylindo's content service, with the
    /// viewer's features (decision 857). The page's visible viewer, read first with the shopper's selection, comes
    /// before the hidden thumbnail's default at each format (decision 858).
    @Test func aCylindoViewerGivesItsARModel() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("cylindo-viewer"))
        let shown =
            "ignoreUnknownFeatures=true&feature=UPHOLSTERY:FAB07&feature=LEG%20FINISH:WAL&feature=WIDTH%201:72"
            + "&feature=OPTION1%20VALUE:FULL%2C%20QUEEN:%202"
        let fallback =
            "ignoreUnknownFeatures=true&feature=UPHOLSTERY:FAB01&feature=LEG%20FINISH:WAL&feature=WIDTH%201:72"
        let base = "https://content.cylindo.com/api/v2/1234/products/MADE-UP-SLEEPER/AR/MADE-UP-SLEEPER"
        #expect(
            listing.pageModels == [
                PageModelLink(url: "\(base).usdz?\(shown)", format: .usdz, source: .cylindoViewer),
                PageModelLink(url: "\(base).glb?\(shown)", format: .glb, source: .cylindoViewer),
                PageModelLink(url: "\(base).usdz?\(fallback)", format: .usdz, source: .cylindoViewer),
                PageModelLink(url: "\(base).glb?\(fallback)", format: .glb, source: .cylindoViewer),
            ])
        // The preparer's order: each format's links in the viewers' order.
        #expect(
            PageModelLink.preferred(listing.pageModels).map(\.url) == [
                "\(base).usdz?\(shown)", "\(base).usdz?\(fallback)", "\(base).glb?\(shown)",
                "\(base).glb?\(fallback)",
            ])
        #expect(!listing.notes.contains(ListingNotes.noPageModel))
    }

    /// A Cylindo viewer's model comes after the page's own links of its format (decision 857).
    @Test func aCylindoModelRanksAfterThePagesOwnLinks() {
        let cylindo = PageModelLink(url: "https://content.cylindo.com/a.usdz", format: .usdz, source: .cylindoViewer)
        let cylindoGLB = PageModelLink(url: "https://content.cylindo.com/a.glb", format: .glb, source: .cylindoViewer)
        let loaded = PageModelLink(url: "https://models.example.com/b.glb", format: .glb, source: .loadedByPage)
        let ar = PageModelLink(url: "https://models.example.com/c.usdz", format: .usdz, source: .arLink)
        #expect(PageModelLink.preferred([cylindoGLB, cylindo, loaded, ar]) == [ar, cylindo, loaded, cylindoGLB])
    }

    /// A file the page downloaded comes after the page's own links of its format (decision 800).
    @Test func aLoadedModelRanksAfterThePagesOwnLinks() {
        let loaded = PageModelLink(url: "https://models.example.com/a.glb", format: .glb, source: .loadedByPage)
        let viewer = PageModelLink(url: "https://models.example.com/b.glb", format: .glb, source: .modelViewer)
        let usdz = PageModelLink(url: "https://models.example.com/c.usdz", format: .usdz, source: .loadedByPage)
        #expect(PageModelLink.preferred([loaded, viewer, usdz]) == [usdz, viewer, loaded])
    }

    /// A brand given as a code the site's name spells out reads as that name; a code nothing spells out, and a brand
    /// that is no code, stay (decision 801).
    @Test func aBrandCodeReadsAsTheSitesName() throws {
        #expect(ListingParser.parse(try ListingParserTests.page("viewer-button")).maker == "Larkspur Supply")
        #expect(ListingParser.spelledOut("ls", by: ["Larkspur Supply"]) == "Larkspur Supply")
        #expect(ListingParser.spelledOut("LSC", by: ["Larkspur & Supply"]) == "LSC")
        #expect(ListingParser.spelledOut("lasc", by: ["Larkspur & Supply Co"]) == "Larkspur & Supply Co")
        #expect(ListingParser.spelledOut("mupc", by: ["MuPC"]) == "MuPC")
        #expect(ListingParser.spelledOut("madeupco", by: ["Made Up Co"]) == "madeupco")
        #expect(ListingParser.spelledOut("hx", by: ["Larkspur Supply"]) == "hx")
        #expect(ListingParser.spelledOut("ls", by: []) == "ls")
        #expect(ListingParser.spelledOut("Ls", by: ["Larkspur Supply"]) == "Ls")
        #expect(ListingParser.spelledOut("Made-Up Works", by: ["Made Up Works"]) == "Made-Up Works")
        var page = try ListingParserTests.page("viewer-button")
        page.siteName = nil
        #expect(ListingParser.parse(page).maker == "ls")
        page.jsonLD.append(#"{"@type": "Organization", "name": "Larkspur Supply"}"#)
        #expect(ListingParser.parse(page).maker == "Larkspur Supply")
    }

    /// A site that gives each size its own page: the variant whose address is this page's gives the price and the photo,
    /// and the page's trail of sections is no selection (decision 1860).
    @Test func theVariantWithThisPagesAddressIsRead() {
        func page(_ address: String) -> ProductPage {
            ProductPage(
                finalURL: address,
                jsonLD: [
                    """
                    {"@type":"ProductGroup","name":"Made-Up Display 65","hasVariant":[
                    {"@type":"Product","name":"Made-Up Display 55","sku":"MK55","image":"https://media.example.com/55.jpg",
                     "offers":{"@type":"Offer","url":"https://shop.example.com/display-mk55","price":799,"priceCurrency":"USD"}},
                    {"@type":"Product","name":"Made-Up Display 65","sku":"MK65","image":"https://media.example.com/65.jpg",
                     "offers":{"@type":"Offer","url":"https://shop.example.com/display-mk65","price":899,"priceCurrency":"USD"}}]}
                    """
                ],
                titleBlockText: "Home\n/\nDisplays\n/\nMK65\nMade-Up Display 65")
        }
        let listing = ListingParser.parse(page("https://shop.example.com/display-mk65?from=mail"))
        #expect(listing.price?.quote.contains("899") == true)
        #expect(listing.photos.map(\.absoluteString) == ["https://media.example.com/65.jpg"])
        #expect(listing.selection?.variantSKU == "MK65")
        #expect(listing.selection?.options.contains { $0.value == "Home" } != true)
        let other = ListingParser.parse(page("https://shop.example.com/displays"))
        #expect(other.price?.quote.contains("799") == true)
        #expect(other.selection == nil)
    }

    /// A photo shown small and declared large is a photo; a thumbnail is not (decision 1857).
    @Test func aPhotoShownSmallIsKept() {
        func image(_ side: Int, declared: Int?) -> ProductPage.PageImage {
            ProductPage.PageImage(
                url: "https://media.example.com/a.jpg", width: side, height: side, alt: "", declaredWidth: declared)
        }
        #expect(ListingParser.isLarge(image(352, declared: 1536)))
        #expect(!ListingParser.isLarge(image(90, declared: 1536)))
        #expect(!ListingParser.isLarge(image(352, declared: 700)))
        #expect(!ListingParser.isLarge(image(352, declared: nil)))
    }

    private static func bed(_ address: String, _ blocks: [String]) -> ProductListing {
        ListingParser.parse(
            ProductPage(
                finalURL: address, canonicalURL: "https://shop.example.com/products/made-up-bed", jsonLD: blocks))
    }

    /// Offers that are each for another size are read as a group's variants (decision 2021).
    @Test func theOfferTheAddressNamesGivesThePrice() {
        let block = """
            {"@type":"Product","name":"Made-Up Bed","brand":"Larkspur","offers":[
              {"@type":"Offer","name":"Twin","url":"https://shop.example.com/products/made-up-bed?variant=201",
               "price":"499.00","priceCurrency":"USD"},
              {"@type":"Offer","name":"King","url":"https://shop.example.com/products/made-up-bed?variant=202",
               "price":"1299.00","priceCurrency":"USD"}]}
            """
        let named = Self.bed("https://shop.example.com/products/made-up-bed?variant=202", [block])
        #expect(named.price?.value.amount == 1299)
        #expect(named.selection?.options.map(\.value) == ["King"])
        #expect(named.notes.contains { $0.hasPrefix("The page offers 2 variants") })
        let unnamed = Self.bed("https://shop.example.com/products/made-up-bed", [block])
        #expect(unnamed.price?.value.amount == 499)
        #expect(unnamed.notes.contains { $0.hasPrefix("The page gives 2 prices") })
    }

    /// One record for each variant: the named one's identifiers and price, and none of one's when none is named
    /// (decision 2021).
    @Test func theRecordTheAddressNamesIsTheProduct() {
        func block(_ size: String, _ variant: Int, _ gtin: String, _ price: Int) -> String {
            """
            {"@type":"Product","name":"Made-Up Bed - \(size)","brand":"Larkspur","gtin13":"\(gtin)",
             "url":"https://shop.example.com/products/made-up-bed?variant=\(variant)",
             "offers":{"@type":"Offer","price":\(price),"priceCurrency":"USD"}}
            """
        }
        let blocks = [block("Twin", 201, "2001234567893", 499), block("King", 202, "2001234567909", 1299)]
        let named = Self.bed("https://shop.example.com/products/made-up-bed?variant=202", blocks)
        #expect(named.price?.value.amount == 1299)
        #expect(named.identifiers.map(\.key).contains("gtin:02001234567909"))
        #expect(!named.identifiers.map(\.key).contains("gtin:02001234567893"))
        let unnamed = Self.bed("https://shop.example.com/products/made-up-bed", blocks)
        #expect(unnamed.name == "Made-Up Bed")
        #expect(unnamed.price?.value.amount == 499)
        #expect(!unnamed.identifiers.contains { $0.key.hasPrefix("gtin:") })
        #expect(unnamed.notes.contains { $0.hasPrefix("The page gives 2 prices") })
        #expect(!unnamed.notes.contains { $0.contains("product records") })
    }

    /// A used one's lower price is not a new one's (decision 2021).
    @Test func aUsedOffersPriceIsNotRead() {
        let listing = Self.bed(
            "https://shop.example.com/products/made-up-bed",
            [
                """
                {"@type":"Product","name":"Made-Up Bed","offers":[
                  {"@type":"Offer","price":300,"priceCurrency":"USD","itemCondition":"https://schema.org/UsedCondition"},
                  {"@type":"Offer","price":700,"priceCurrency":"USD","itemCondition":"https://schema.org/NewCondition"}]}
                """
            ])
        #expect(listing.price?.value.amount == 700)
        #expect(!listing.notes.contains { $0.hasPrefix("The page gives") })
    }
}
