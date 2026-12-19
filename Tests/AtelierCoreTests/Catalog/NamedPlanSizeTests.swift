import Foundation
import Testing

@testable import AtelierCore

/// `ProductDimensions.planSize(inName:)`: a plan size written in a product's or a variant's name (decision 1140).
struct NamedPlanSizeTests {
    private func feet(_ feet: Double, _ inches: Double = 0) -> Double {
        feet * Length.metersPerFoot + inches * Length.metersPerInch
    }

    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-6 }

    @Test func readsFeetAndInchesPairsInAName() throws {
        let size = try #require(ProductDimensions.planSize(inName: "Example Rug - 9'3\" X 13' - Example Maker"))
        #expect(close(size.first, feet(9, 3)))
        #expect(close(size.second, feet(13)))
        #expect(!size.isRound)
        let small = try #require(ProductDimensions.planSize(inName: "Example Rug - 2'7\" X 7'6\" - Example Maker"))
        #expect(close(small.first, feet(2, 7)))
        #expect(close(small.second, feet(7, 6)))
        let typed = try #require(ProductDimensions.planSize(inName: "Made-up Runner 2′ 6″ × 8′"))
        #expect(close(typed.longer, feet(8)))
    }

    @Test func aRoundRugsDiameterIsBothLengths() throws {
        let size = try #require(ProductDimensions.planSize(inName: "Example Rug - 7'10\" Round - Example Maker"))
        #expect(size.isRound)
        #expect(close(size.first, feet(7, 10)))
        #expect(close(size.second, feet(7, 10)))
    }

    @Test func aLengthWithoutAUnitTakesTheOthers() throws {
        let size = try #require(ProductDimensions.planSize(inName: "Made-up Wool Rug 5 x 8 ft"))
        #expect(close(size.first, feet(5)))
        #expect(close(size.second, feet(8)))
        let metric = try #require(ProductDimensions.planSize(inName: "Made-up Rug 160 x 230 cm"))
        #expect(close(metric.first, 1.6))
        #expect(close(metric.second, 2.3))
    }

    @Test func readsNothingItCannotTellApart() {
        for name in [
            "Made-up Kilim Area Rug 10x7",  // no unit at all
            "Made-up Mat 21\"W x 34\"L",  // lettered
            "Made-up Sofa 84 x 38 x 33 in",  // three lengths
            "Made-up Rug Set 5' x 8' and 8' x 10'",  // two sizes
            "Made-up Linen Sofa",  // none
            "Made-up Rug 40' x 50'",  // past 6 m
        ] {
            #expect(ProductDimensions.planSize(inName: name) == nil, "\(name)")
        }
        #expect(ProductDimensions.planSize(inName: "Made-up Rug 5' x 8', also 5' x 8'") != nil)
    }
}
