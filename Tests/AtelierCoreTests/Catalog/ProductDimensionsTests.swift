import Foundation
import Testing

@testable import AtelierCore

/// `ProductDimensions`: a page's dimensions read by Core (decision 432).
struct ProductDimensionsTests {
    @Test func readsMixedFractions() throws {
        for text in ["18 1/8 \"", "18 1/8\"", "18-1/8\"", "18 1/8 in", "18⅛\"", "18 1/8''"] {
            let meters = try #require(ProductDimensions.length(text), "\(text)")
            #expect(abs(meters - 0.460375) < 1e-6, "\(text)")
        }
        #expect(ProductDimensions.length("45,5 cm").map { abs($0 - 0.455) < 1e-9 } == true)
        #expect(ProductDimensions.length("84\"").map { abs($0 - 2.1336) < 1e-9 } == true)
        #expect(ProductDimensions.length("7' 0\"").map { abs($0 - 2.1336) < 1e-9 } == true)
        #expect(ProductDimensions.length("eighteen inches") == nil)
    }

    @Test func readsQuantitativeValues() {
        #expect(ProductDimensions.length(value: 60, unitCode: "CMT") == 0.6)
        #expect(ProductDimensions.length(value: 30, unitCode: "INH").map { abs($0 - 0.762) < 1e-9 } == true)
        #expect(ProductDimensions.length(value: 600, unitCode: "MMT") == 0.6)
        #expect(ProductDimensions.length(value: 2, unitCode: "MTR") == 2)
        #expect(ProductDimensions.length(value: 2, unitCode: "KGM") == nil)
    }

    @Test func assignsByLetterInAnyOrder() throws {
        let wayfair = ProductDimensions.overall("32.3'' H X 65.8'' W X 32.3'' D")
        #expect(abs(try #require(wayfair.width) - 1.67132) < 1e-6)
        #expect(abs(try #require(wayfair.depth) - 0.82042) < 1e-6)
        #expect(abs(try #require(wayfair.height) - 0.82042) < 1e-6)
        let other = ProductDimensions.overall("30\"D x 60\"W x 34\"H")
        #expect(abs(try #require(other.width) - 1.524) < 1e-6)
        #expect(abs(try #require(other.depth) - 0.762) < 1e-6)
        #expect(abs(try #require(other.height) - 0.8636) < 1e-6)
        let words = ProductDimensions.overall("Width: 84 x Depth: 38 x Height: 33 in")
        #expect(abs(try #require(words.width) - 2.1336) < 1e-6)
        #expect(abs(try #require(words.height) - 0.8382) < 1e-6)
        let metric = ProductDimensions.overall("W 200 cm × D 90 cm × H 80 cm")
        #expect(metric.width == 2 && metric.depth == 0.9 && metric.height == 0.8)
    }

    @Test func unletteredRunYieldsNothing() {
        let run = ProductDimensions.overall("84 x 38 x 33 in")
        #expect(run.width == nil && run.depth == nil && run.height == nil)
    }

    @Test func refusesOverSixMeters() {
        #expect(ProductDimensions.length("7 m") == nil)
        #expect(ProductDimensions.length("300\"") == nil)
        #expect(ProductDimensions.length(value: 700, unitCode: "CMT") == nil)
        #expect(ProductDimensions.length("0 in") == nil)
    }
}
