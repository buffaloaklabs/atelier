import Foundation
import Testing

@testable import AtelierStudio

/// Whether a cropped picture's shape agrees with the piece's width and height, a quarter turn swapping them (decision
/// 1195).
struct ArtAspectTests {
    @Test func aMatchingShapeDoesNotDisagree() throws {
        let disagreement = try #require(
            ArtAspect.disagreement(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
        #expect(abs(disagreement) < 1e-9)
        #expect(!ArtAspect.disagrees(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
    }

    @Test func sixPercentDisagrees() throws {
        let disagreement = try #require(
            ArtAspect.disagreement(pixelWidth: 424, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
        #expect(abs(disagreement - 0.06) < 0.001)
        #expect(ArtAspect.disagrees(pixelWidth: 424, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
        #expect(ArtAspect.disagrees(pixelWidth: 376, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
        #expect(!ArtAspect.disagrees(pixelWidth: 412, pixelHeight: 600, quarterTurns: 0, width: 0.6096, height: 0.9144))
    }

    @Test func aQuarterTurnSwapsTheAspect() {
        #expect(ArtAspect.disagrees(pixelWidth: 600, pixelHeight: 400, quarterTurns: 0, width: 0.6096, height: 0.9144))
        #expect(!ArtAspect.disagrees(pixelWidth: 600, pixelHeight: 400, quarterTurns: 1, width: 0.6096, height: 0.9144))
        #expect(!ArtAspect.disagrees(pixelWidth: 600, pixelHeight: 400, quarterTurns: 3, width: 0.6096, height: 0.9144))
        #expect(
            !ArtAspect.disagrees(pixelWidth: 600, pixelHeight: 400, quarterTurns: -1, width: 0.6096, height: 0.9144))
        #expect(ArtAspect.disagrees(pixelWidth: 600, pixelHeight: 400, quarterTurns: 2, width: 0.6096, height: 0.9144))
    }

    @Test func aMissingSizeGivesNil() {
        #expect(
            ArtAspect.disagreement(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: nil, height: 0.9) == nil)
        #expect(
            ArtAspect.disagreement(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: 0.6, height: nil) == nil)
        #expect(
            ArtAspect.disagreement(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: 0, height: 0.9) == nil)
        #expect(
            ArtAspect.disagreement(pixelWidth: 0, pixelHeight: 600, quarterTurns: 0, width: 0.6, height: 0.9) == nil)
        #expect(!ArtAspect.disagrees(pixelWidth: 400, pixelHeight: 600, quarterTurns: 0, width: nil, height: nil))
    }
}
