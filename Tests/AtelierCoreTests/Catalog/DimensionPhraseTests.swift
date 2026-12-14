import Foundation
import Testing

@testable import AtelierCore

/// A description's lettered dimension phrases, read by Core (decision 868): made-up descriptions only.
struct DimensionPhraseTests {
    private func near(_ value: Double?, _ expected: Double) -> Bool {
        guard let value else { return false }
        return abs(value - expected) < 0.0005
    }

    @Test func letteredRunReadsEachAxis() {
        let size = ProductDimensions.described("Made-up sofa. 84\"W x 38\"D x 30\"H, in oat linen.")
        #expect(near(size.width, 2.1336))
        #expect(near(size.depth, 0.9652))
        #expect(near(size.height, 0.762))
    }

    @Test func wordsReadAsLetters() {
        let size = ProductDimensions.described("It is 84 inches wide, 38 inches deep and 30 inches tall.")
        #expect(near(size.width, 2.1336))
        #expect(near(size.depth, 0.9652))
        #expect(near(size.height, 0.762))
    }

    @Test func labelsBeforeNumbers() {
        let size = ProductDimensions.described("Width: 213 cm; Depth: 97 cm; Height: 76 cm")
        #expect(near(size.width, 2.13))
        #expect(near(size.depth, 0.97))
        #expect(near(size.height, 0.76))
    }

    @Test func seatHeightIsNotTheHeight() {
        let size = ProductDimensions.described("Seat height 18 in. Overall: W 84 in, D 38 in")
        #expect(near(size.width, 2.1336))
        #expect(near(size.depth, 0.9652))
        #expect(size.height == nil)
    }

    @Test func unletteredRunIsUnknown() {
        let size = ProductDimensions.described("Measures 84 x 38 x 30 in.")
        #expect(size.width == nil && size.depth == nil && size.height == nil)
        #expect(ProductDimensions.phrases(in: "Measures 84 x 38 x 30 in.").isEmpty)
    }

    @Test func longProseIsSearchedNotSplit() {
        let filler = String(repeating: "Soft, deep, and made to last, with x-stitched seams; ", count: 12)
        let size = ProductDimensions.described(filler + "Overall W 84 in. " + filler)
        #expect(near(size.width, 2.1336))
        #expect(size.depth == nil)
    }

    @Test func wordsInsideWordsAreNotLetters() {
        #expect(ProductDimensions.phrases(in: "Wood and wool, 2 drawers, holds 3 hats.").isEmpty)
    }

    @Test func phrasesAreWrittenPlainly() {
        #expect(ProductDimensions.phrases(in: "84\"W x 38\"D") == ["84 in W", "38 in D"])
    }
}
