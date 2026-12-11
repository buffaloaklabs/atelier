import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Photos of other products and fabric swatches on a product page (decisions 565 and 566), over a made-up page: the
/// made-up Zorvane sectional, a related made-up Quillet sectional, and two made-up fabric swatches.
struct PhotoTextTests {
    static let name = "Zorvane 2-Piece Sectional Sofa With Chaise"
    static let img = "https://img.example.com/zorvane/"

    static func page() -> ProductPage {
        let record = """
            {"@context": "https://schema.org/", "@type": "Product", "name": "\(name)",
             "brand": {"@type": "Brand", "name": "Made-Up Sofa Co."},
             "offers": {"@type": "Offer", "price": "3100.00", "priceCurrency": "USD"}}
            """
        return ProductPage(
            finalURL: "https://www.example.com/products/zorvane-sectional", title: name, jsonLD: [record],
            images: [
                ProductPage.PageImage(
                    url: img + "front.jpg", width: 1600, height: 1200,
                    alt: "Fennel Snow with Walnut Legs - Right Hand Facing Chaise"),
                ProductPage.PageImage(url: img + "plain.jpg", width: 1600, height: 1200, alt: ""),
                ProductPage.PageImage(
                    url: img + "quillet-sectional-walnut-table.jpg", width: 1600, height: 1200,
                    alt: "Quillet 3-Piece Sectional Sofa With Corner Seat"),
                ProductPage.PageImage(url: img + "swatch-1.jpg", width: 728, height: 728, alt: ""),
                ProductPage.PageImage(url: img + "swatch-1.jpg", width: 728, height: 728, alt: "Fennel Snow"),
                ProductPage.PageImage(url: img + "swatch-2.jpg", width: 728, height: 728, alt: "Tarrow Moss"),
            ],
            visibleText: "\(name)\nFennel Snow · Right Hand Facing Chaise · Walnut",
            titleBlockText: "\(name)\nFennel Snow · Right Hand Facing Chaise · Walnut")
    }

    @Test func anotherProductIsNamedByItsOwnWords() {
        #expect(PhotoText.distinctive(Self.name) == ["zorvane"])
        #expect(PhotoText.namesOtherProduct("Quillet 3-Piece Sectional Sofa With Corner Seat", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("Zorvane 2-Piece Sectional Sofa", productName: Self.name))
        #expect(
            !PhotoText.namesOtherProduct(
                "Fennel Snow with Walnut Legs - Right Hand Facing Chaise", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("Grey sectional sofa in a living room", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("", productName: Self.name))
    }

    /// A material, a built-in finish or the selection's own values before the noun never name another product, so
    /// this product's best photo is not sunk by its alt text (decision 601).
    @Test func theProductsOwnFinishWordsNameNoOtherProduct() throws {
        let selection = try #require(ListingParser.parse(Self.page()).selection)
        #expect(!PhotoText.namesOtherProduct("Walnut Leg Sofa", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("Velvet Sectional Sofa", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("White Oak Sofa", productName: Self.name))
        #expect(PhotoText.namesOtherProduct("Fennel Snow Sofa", productName: Self.name))
        #expect(!PhotoText.namesOtherProduct("Fennel Snow Sofa", productName: Self.name, selection: selection))
        #expect(
            PhotoText.namesOtherProduct(
                "Quillet 3-Piece Sectional Sofa With Corner Seat", productName: Self.name, selection: selection))
        let match = SelectionPhotoMatch.match(
            text: "Fennel Snow Sofa | front.jpg", selection: selection, productName: Self.name)
        #expect(!match.namesOtherProduct)
    }

    /// A photo naming another product matches nothing, whatever its file name says, and ranks below a photo naming
    /// nothing (decision 565).
    @Test func anotherProductsPhotoMatchesNothingAndRanksLast() throws {
        let listing = ListingParser.parse(Self.page())
        let selection = try #require(listing.selection)
        let other = SelectionPhotoMatch.match(
            text: "Quillet 3-Piece Sectional Sofa With Corner Seat | quillet-sectional-walnut-table.jpg",
            selection: selection, productName: Self.name)
        #expect(other.namesOtherProduct && other.legs == nil && other.fabric == nil && other.hand == .unknown)
        let plain = SelectionPhotoMatch.match(text: "plain.jpg", selection: selection, productName: Self.name)
        let stats = PhotoStats(pixelWidth: 1600, pixelHeight: 1200, borderWhiteness: 1, coverage: 0.45)
        #expect(ProductPhotoRanking.rank([stats, stats], matches: [other, plain]) == [1, 0])
        #expect(listing.photos.last?.lastPathComponent == "quillet-sectional-walnut-table.jpg")
    }

    /// A swatch is never offered as a photo, by any of its images, and the selected fabric's stays a swatch
    /// (decision 566).
    @Test func aSwatchIsNotAPhoto() {
        let listing = ListingParser.parse(Self.page())
        let photos = listing.photos.map(\.lastPathComponent)
        #expect(photos == ["front.jpg", "plain.jpg", "quillet-sectional-walnut-table.jpg"])
        #expect(listing.swatches?.map(\.lastPathComponent) == ["swatch-1.jpg"])
        #expect(
            !PhotoText.looksLikeSwatch(
                ProductPage.PageImage(url: Self.img + "a.jpg", width: 1000, height: 1000, alt: "Zorvane Sofa"),
                productName: Self.name, selection: nil))
    }

    /// A Shopify-style variant photo whose alt text is the variant's value stays a photo: named in the JSON-LD or
    /// og:image it is never a swatch, and elsewhere its value marks a swatch only on a square or small image
    /// (decision 602).
    @Test func aVariantPhotoNamedByItsValueStaysAPhoto() throws {
        var page = Self.page()
        let record = """
            {"@context": "https://schema.org/", "@type": "Product", "name": "\(Self.name)",
             "image": ["\(Self.img)variant-fennel-snow.jpg"],
             "offers": {"@type": "Offer", "price": "3100.00", "priceCurrency": "USD"}}
            """
        page.jsonLD = [record]
        page.images += [
            ProductPage.PageImage(
                url: Self.img + "variant-fennel-snow.jpg", width: 2048, height: 2048, alt: "Fennel Snow"),
            ProductPage.PageImage(url: Self.img + "gallery-snow.jpg", width: 1600, height: 1200, alt: "Fennel Snow"),
            ProductPage.PageImage(url: Self.img + "chip-snow.jpg", width: 300, height: 200, alt: "Fennel Snow"),
        ]
        let listing = ListingParser.parse(page)
        let photos = listing.photos.map(\.lastPathComponent)
        #expect(photos.first == "variant-fennel-snow.jpg")
        #expect(photos.contains("gallery-snow.jpg") && !photos.contains("chip-snow.jpg"))
        #expect(!photos.contains("swatch-1.jpg"))
    }

    /// A photo of a feature or detail, by its file name with no product words said of it, ranks below the other
    /// hand's photo and above another product's; a plain shot with no words keeps its place (decision 567).
    @Test func aDetailRanksBelowTheOtherHand() throws {
        #expect(PhotoText.showsDetail("zorvane-frame-cutaway.jpg", productName: Self.name))
        #expect(PhotoText.showsDetail(" | layered_foam_construction.jpg", productName: Self.name))
        #expect(!PhotoText.showsDetail("front-view-of-the-zorvane.jpg", productName: Self.name))
        #expect(!PhotoText.showsDetail("Zorvane Sectional Sofa | frame.jpg", productName: Self.name))
        #expect(!PhotoText.showsDetail("Right Hand Facing Chaise | cover.jpg", productName: Self.name))
        let selection = try #require(ListingParser.parse(Self.page()).selection)
        let texts = [
            "made-up-hero.jpg",
            "kiln-dried-frame.jpg",
            "Fennel Snow with Walnut Legs - Left Hand Facing Chaise | left.jpg",
            "Quillet 3-Piece Sectional Sofa With Corner Seat | quillet.jpg",
            "Fennel Snow with Walnut Legs - Right Hand Facing Chaise | right.jpg",
        ]
        let matches = texts.map { SelectionPhotoMatch.match(text: $0, selection: selection, productName: Self.name) }
        #expect(matches[1].showsDetail && !matches[0].showsDetail)
        let stats = Array(
            repeating: PhotoStats(pixelWidth: 1600, pixelHeight: 1200, borderWhiteness: 1, coverage: 0.45), count: 5)
        #expect(ProductPhotoRanking.rank(stats, matches: matches) == [4, 0, 2, 1, 3])
    }
}
