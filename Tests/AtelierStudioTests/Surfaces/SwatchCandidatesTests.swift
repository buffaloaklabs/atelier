import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The swatch candidates a surface's page offers: the product's images, then Open Graph's, then the swatches the
/// photos leave out, large enough and at most twelve (decision 1189).
struct SwatchCandidatesTests {
    @Test func takesTheProductsImagesThenOpenGraphThenRejectedSwatches() throws {
        let page = try ListingParserTests.page("surface-wallpaper-half-drop")
        #expect(
            SwatchCandidates.collect(page).map(\.absoluteString) == [
                "https://images.example.com/wallcoverings/fernhollow-trellis-roll.jpg?w=1200",
                "https://images.example.com/wallcoverings/fernhollow-trellis-room.jpg",
                "https://images.example.com/wallcoverings/fernhollow-trellis-swatch.jpg",
            ])
    }

    @Test func eachImageIsTakenOnceByItsAddressWithoutQuery() {
        let ld = #"{"@type": "Product", "name": "Made-Up Grid", "image": ["https://images.example.com/a.jpg?w=1"]}"#
        let page = ProductPage(
            finalURL: "https://www.example.com/grid", jsonLD: [ld],
            images: [
                ProductPage.PageImage(
                    url: "https://images.example.com/a.jpg?w=2", width: 800, height: 800, alt: "Detail")
            ],
            openGraphImages: ["https://images.example.com/a.jpg"])
        #expect(SwatchCandidates.collect(page).map(\.absoluteString) == ["https://images.example.com/a.jpg?w=1"])
    }

    @Test func skipsSmallImagesAndKeepsTwelve() {
        var images: [ProductPage.PageImage] = []
        for index in 0..<20 {
            images.append(
                ProductPage.PageImage(
                    url: "https://images.example.com/swatch-\(index).jpg", width: 400, height: 400, alt: "Colorway",
                    inControl: true))
            if index < 5 {
                images.append(
                    ProductPage.PageImage(
                        url: "https://images.example.com/small-\(index).jpg", width: 100, height: 100, alt: "Colorway",
                        inControl: true))
            }
        }
        let page = ProductPage(finalURL: "https://www.example.com/grid", images: images)
        let found = SwatchCandidates.collect(page)
        #expect(found.count == SwatchCandidates.maximumCount)
        #expect(found.allSatisfy { $0.lastPathComponent.hasPrefix("swatch-") })
        #expect(found.first?.lastPathComponent == "swatch-0.jpg")
    }

    @Test func aLazyImageCountsByItsDeclaredWidth() {
        let page = ProductPage(
            finalURL: "https://www.example.com/grid",
            images: [
                ProductPage.PageImage(
                    url: "https://images.example.com/lazy-large.jpg", width: 0, height: 0, alt: "Colorway",
                    declaredWidth: 800, inControl: true),
                ProductPage.PageImage(
                    url: "https://images.example.com/lazy-small.jpg", width: 0, height: 0, alt: "Colorway",
                    declaredWidth: 200, inControl: true),
                ProductPage.PageImage(
                    url: "https://images.example.com/lazy-unknown.jpg", width: 0, height: 0, alt: "Colorway",
                    inControl: true),
            ])
        #expect(SwatchCandidates.collect(page).map(\.lastPathComponent) == ["lazy-large.jpg"])
    }

    /// The record names `chip.jpg`, which the page shows small first and large later: the largest image at the
    /// address decides, so it is kept.
    @Test func theLargestImageAtAnAddressDecides() {
        let ld = #"{"@type": "Product", "name": "Made-Up Chip", "image": ["https://images.example.com/chip.jpg"]}"#
        let page = ProductPage(
            finalURL: "https://www.example.com/grid", jsonLD: [ld],
            images: [
                ProductPage.PageImage(url: "https://images.example.com/chip.jpg?w=80", width: 80, height: 80, alt: ""),
                ProductPage.PageImage(
                    url: "https://images.example.com/chip.jpg?w=1200", width: 1200, height: 900,
                    alt: "Made-Up Chip in a sitting room"),
            ])
        #expect(SwatchCandidates.collect(page).map(\.absoluteString) == ["https://images.example.com/chip.jpg"])
    }
}
