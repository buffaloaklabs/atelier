import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The gaps the live page check found (decision 450), over made-up pages: a product group read as the product, a seller
/// proposed as the maker, the dimensions sections read first, other products' sizes skipped, and refusal pages told
/// apart from product pages.
struct ListingPageGapsTests {
    @Test func aProductGroupIsReadAsTheProduct() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("product-group"))
        #expect(listing.name == "Made-Up Harbor Sofa (72\"–90\")")
        #expect(listing.price?.value == Money(amount: 1499, currency: "USD"))
        #expect(listing.photos.map(\.absoluteString).first == "https://img.example.com/harbor-sofa-1.jpg")
        #expect(listing.notes.contains { $0.contains("2 variants") })
        #expect(!listing.notes.contains("No product record was found on the page."))
    }

    @Test func aSellerIsProposedAsTheMakerButMakesNoPartNumber() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("product-group"))
        #expect(listing.maker == "Northwind Home")
        #expect(listing.notes.contains("The page names no brand; the maker proposed is its seller, Northwind Home."))
        #expect(!listing.identifiers.contains { $0.key.hasPrefix("mpn:") })
    }

    @Test func theDimensionsSectionComesFirst() throws {
        let listing = ListingParser.parse(try ListingParserTests.page("product-group"))
        let width = try #require(listing.dimensions.width)
        #expect(abs(width.value - 90 * 0.0254) < 1e-9)
        #expect(abs((listing.dimensions.depth?.value ?? 0) - 38 * 0.0254) < 1e-9)
        #expect(abs((listing.dimensions.height?.value ?? 0) - 34 * 0.0254) < 1e-9)
        #expect(width.quote.hasPrefix("Overall: 90\""))
    }

    @Test func anotherProductsSizeIsSkipped() throws {
        var page = try ListingParserTests.page("product-group")
        page.detailsText = nil
        let listing = ListingParser.parse(page)
        #expect(listing.dimensions.width == nil)
        #expect(listing.dimensions.depth == nil)
    }

    @Test func ownTextEndsASkippedSectionAtTheProductsOwnHeading() {
        let text = "Name\nShop the Collection\nOttoman\n60\"W x 16\"D\nDimensions\n84\" W x 36\" D x 30\" H"
        #expect(ListingParser.ownText(text) == "Name\nDimensions\n84\" W x 36\" D x 30\" H")
    }

    @Test(arguments: ["blocked", "refusal-page"])
    func aRefusalPageNamesTheSite(_ name: String) throws {
        let page = try ListingParserTests.page(name)
        let refusal = try #require(page.refusal)
        #expect(refusal == .blocked(site: "shop.example.com", status: nil))
        #expect(refusal.description == "shop.example.com refused to show the page to Drawing Room.")
    }

    @Test func aProductPageIsNotARefusal() throws {
        for name in ["product-group", "jsonld-product-3dmodel", "visible-text-only", "microdata-gtin"] {
            #expect(try ListingParserTests.page(name).refusal == nil, "\(name)")
        }
    }

    @Test func aBlockedStatusNamesTheSiteAndTheStatus() {
        #expect(
            PageLoadError.blocked(site: "shop.example.com", status: 403).description
                == "shop.example.com refused to show the page to Drawing Room (HTTP 403).")
        #expect(ProductPage.site(of: "https://www.shop.example.com/p/a") == "shop.example.com")
        #expect(ProductPage.site(of: "file:///tmp/a.html") == "The site")
    }
}
