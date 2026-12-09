import AtelierStudio
import Testing

/// Which product photo to generate from (P13, decision 445).
struct ProductPhotoRankingTests {
    private static func stats(_ side: Int = 1200, white: Double, coverage: Double) -> PhotoStats {
        PhotoStats(pixelWidth: side, pixelHeight: side, borderWhiteness: white, coverage: coverage)
    }

    @Test func cleanProductFirst() {
        let photos = [
            Self.stats(white: 0.2, coverage: 0.9),  // a room scene
            Self.stats(white: 0.99, coverage: 0.7),  // clean, large in frame
            Self.stats(white: 0.98, coverage: 0.42),  // clean, nearest the ideal
            Self.stats(white: 0.99, coverage: 0.03),  // an infographic's thin lines
        ]
        #expect(ProductPhotoRanking.rank(photos) == [2, 1, 0, 3])
        #expect(ProductPhotoRanking.preselected(photos) == 2)
    }

    @Test func roomSceneIsNotClean() {
        #expect(!ProductPhotoRanking.isClean(Self.stats(white: 0.3, coverage: 0.95)))
        #expect(!ProductPhotoRanking.isClean(Self.stats(white: 0.96, coverage: 0.9)))
        #expect(ProductPhotoRanking.isClean(Self.stats(white: 0.95, coverage: 0.08)))
    }

    @Test func tinyPhotosRankLast() {
        let photos = [Self.stats(300, white: 0.99, coverage: 0.45), Self.stats(white: 0.1, coverage: 0.9)]
        #expect(ProductPhotoRanking.rank(photos) == [1, 0])
        #expect(ProductPhotoRanking.preselected(photos) == nil)
    }

    @Test func noCleanPhotoPreselectsNothing() {
        let photos = [Self.stats(white: 0.5, coverage: 0.5), Self.stats(white: 0.99, coverage: 0.95)]
        #expect(ProductPhotoRanking.preselected(photos) == nil)
        #expect(ProductPhotoRanking.preselected([]) == nil)
    }
}
