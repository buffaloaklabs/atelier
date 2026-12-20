import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The words the tile sheet shows (decision 1189).
struct TileTextTests {
    @Test func plankWordsReadAsTheSpecShows() {
        #expect(TileText.planks(count: 6, faceWidth: 0.127) == "6 planks × 5″ = 30″ wide")
        #expect(TileText.planks(count: 1, faceWidth: 0.1397) == "1 plank × 5½″ = 5½″ wide")
    }

    private func tile(match: SurfaceTile.Match, width: Double, height: Double) -> SurfaceTile {
        let (columns, rows): (Double, Double) =
            switch match {
            case .straight: (1, 1)
            case .halfDrop: (2, 1)
            case .offset(let denominator): (1, Double(denominator))
            }
        return SurfaceTile(
            width: columns * width, height: rows * height, match: match, repeatWidth: width, repeatHeight: height,
            widthSource: .page, heightSource: .page,
            original: SurfaceTile.Original(
                digest: String(repeating: "0", count: 64), fileExtension: .png, pixelWidth: 10, pixelHeight: 10),
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 10, height: 10))
    }

    @Test func aSummaryNamesTheMatch() {
        #expect(
            TileText.summary(tile(match: .halfDrop, width: 0.5334, height: 0.6858))
                == "Tiled · 1′ 9″ × 2′ 3″ repeat · half drop")
        #expect(
            TileText.summary(tile(match: .straight, width: 0.3048, height: 0.6096))
                == "Tiled · 1′ 0″ × 2′ 0″ repeat · straight")
        #expect(
            TileText.summary(tile(match: .offset(denominator: 3), width: 0.3048, height: 0.6096))
                == "Tiled · 1′ 0″ × 2′ 0″ repeat · ⅓ offset")
    }

    @Test func theNotesReadAsTheSheetShowsThem() {
        #expect(
            TileText.notDrawnAsLaid("herringbone")
                == "Herringbone is drawn as its swatch repeated straight, not as laid.")
        #expect(TileText.unconfirmed == "Counted from the swatch: check it, then Accept.")
        #expect(TileText.headsetShowsColor == "Tiled finishes show as their color on the headset.")
        #expect(TileText.aspectDisagrees(percent: 14).contains("14%"))
    }
}
