import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Finding a drawn artwork's rectangle, frame included, against a plain margin, and keeping the whole image when the
/// margin is not plain, an edge is faint, the art fills the photo or the object is small (decision 1195).
struct ArtworkFinderTests {
    private let size = (width: 600, height: 650)
    private let art = SurfaceTile.PixelRect(x: 150, y: 100, width: 300, height: 450)

    private func expectNear(
        _ crop: SurfaceTile.PixelRect, _ expected: SurfaceTile.PixelRect, within tolerance: Int = 2,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(crop.x - expected.x) <= tolerance, "x \(crop.x)", sourceLocation: sourceLocation)
        #expect(abs(crop.y - expected.y) <= tolerance, "y \(crop.y)", sourceLocation: sourceLocation)
        #expect(
            abs(crop.x + crop.width - expected.x - expected.width) <= tolerance, "right \(crop.x + crop.width)",
            sourceLocation: sourceLocation)
        #expect(
            abs(crop.y + crop.height - expected.y - expected.height) <= tolerance, "bottom \(crop.y + crop.height)",
            sourceLocation: sourceLocation)
    }

    private func expectWhole(
        _ finding: ArtworkFinding, _ image: SwatchImage, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(finding.whole != nil, sourceLocation: sourceLocation)
        #expect(
            finding.crop == SurfaceTile.PixelRect(x: 0, y: 0, width: image.width, height: image.height),
            sourceLocation: sourceLocation)
        #expect(finding.fill == 1, sourceLocation: sourceLocation)
    }

    @Test func findsArtOnAPlainMargin() {
        let image = MadeUpArtwork.photo(size: size, art: art)
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == nil)
        expectNear(finding.crop, art)
        #expect(abs(finding.fill - 0.346) < 0.005)
    }

    @Test func theFrameIsCroppedNotThePrintInsideTheMat() {
        let image = MadeUpArtwork.photo(size: size, art: art, frame: 12, mat: 30)
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == nil)
        expectNear(finding.crop, art)
    }

    @Test func aDropShadowIsLeftOut() {
        let plain = ArtworkFinder.find(in: MadeUpArtwork.photo(size: size, art: art))
        let shadowed = ArtworkFinder.find(in: MadeUpArtwork.photo(size: size, art: art, shadow: 14))
        #expect(shadowed.whole == nil)
        expectNear(shadowed.crop, plain.crop)
        expectNear(shadowed.crop, art)
    }

    @Test func aGradientLitMarginStillFindsTheArt() {
        let image = MadeUpArtwork.photo(size: size, art: art, frame: 12, gradient: 0.08, noise: 0.02)
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == nil)
        expectNear(finding.crop, art)
    }

    @Test func aFaintEdgeKeepsTheWholeImage() {
        let image = MadeUpArtwork.photo(size: size, art: art, paleLeftThird: true)
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == .faintEdge)
        expectWhole(finding, image)
    }

    @Test func aRoomShotKeepsTheWholeImage() {
        let image = MadeUpArtwork.roomShot(size: (width: 640, height: 480))
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == .noPlainMargin)
        expectWhole(finding, image)
    }

    /// Coordinator ruling F2: a photo that is all art has no plain margin, so any whole result leaves it as it is.
    @Test func artFillingTheFrameIsLeftAsItIs() {
        let image = MadeUpArtwork.photo(
            size: (width: 300, height: 400), art: SurfaceTile.PixelRect(x: 0, y: 0, width: 300, height: 400))
        let finding = ArtworkFinder.find(in: image)
        expectWhole(finding, image)
    }

    /// Coordinator ruling F2: `.alreadyTheArt` is reached by a print on a plain ground whose motif runs off all four
    /// edges, so the ranking's tier for it can be reached.
    @Test func aPrintBleedingOffEveryEdgeIsAlreadyTheArt() {
        let image = MadeUpArtwork.poster(size: (width: 400, height: 500))
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == .alreadyTheArt)
        expectWhole(finding, image)
    }

    @Test func aSmallObjectIsNotTakenForTheArt() {
        // 130 × 150 in 600 × 650 is 5% of the image.
        let small = SurfaceTile.PixelRect(x: 235, y: 250, width: 130, height: 150)
        let image = MadeUpArtwork.photo(size: size, art: small)
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == .tooSmall)
        expectWhole(finding, image)
    }

    @Test func aTinyImageIsTooSmall() {
        let image = MadeUpArtwork.photo(
            size: (width: 15, height: 40), art: SurfaceTile.PixelRect(x: 4, y: 10, width: 7, height: 20))
        let finding = ArtworkFinder.find(in: image)
        #expect(finding.whole == .tooSmall)
        expectWhole(finding, image)
    }

    struct Extreme: Sendable, CustomStringConvertible {
        let width: Int
        let height: Int
        let art: SurfaceTile.PixelRect
        var description: String { "\(width) × \(height), art at \(art.x), \(art.y)" }
    }

    @Test(arguments: [
        Extreme(width: 40, height: 40, art: SurfaceTile.PixelRect(x: 10, y: 10, width: 20, height: 20)),
        Extreme(width: 4000, height: 300, art: SurfaceTile.PixelRect(x: 1500, y: 50, width: 600, height: 200)),
        Extreme(width: 4096, height: 4096, art: SurfaceTile.PixelRect(x: 1024, y: 1024, width: 2048, height: 2048)),
        Extreme(width: 600, height: 650, art: SurfaceTile.PixelRect(x: 2, y: 2, width: 596, height: 646)),
        Extreme(width: 600, height: 650, art: SurfaceTile.PixelRect(x: 2, y: 200, width: 300, height: 300)),
    ])
    func extremeImagesNeverCrashOrCropOutside(_ extreme: Extreme) {
        let image = MadeUpArtwork.photo(size: (extreme.width, extreme.height), art: extreme.art, frame: 4)
        let crop = ArtworkFinder.find(in: image).crop
        #expect(crop.x >= 0 && crop.y >= 0)
        #expect(crop.x + crop.width <= image.width)
        #expect(crop.y + crop.height <= image.height)
        #expect(crop.width >= TileCropGeometry.minimumSide)
        #expect(crop.height >= TileCropGeometry.minimumSide)
    }
}
