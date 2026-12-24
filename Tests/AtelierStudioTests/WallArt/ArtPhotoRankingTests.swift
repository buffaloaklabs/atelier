import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Ranking a page's photos of wall art, best first (decision 1196).
struct ArtPhotoRankingTests {
    private func candidates(_ images: [SwatchImage], width: Double? = nil, height: Double? = nil) async throws
        -> [ArtCandidate]
    {
        let folder = try ArtPhotos.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let files = try images.enumerated().map { index, image in
            try ArtPhotos.write(ArtPhotos.encoded(image), named: "photo-\(index).png", in: folder)
        }
        return await ArtPhotos.reader().candidates(files: files, width: width, height: height)
    }

    @Test func theArtAloneRanksAboveARoomShot() async throws {
        let room = MadeUpArtwork.roomShot(size: (width: 640, height: 480))
        let art = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let ranked = try await candidates([room, art])
        #expect(ranked.map(\.pageIndex) == [1, 0])
    }

    @Test func theAspectThatAgreesRanksFirst() async throws {
        // The first fills 35% of its photo at 2:3; the second 17% at 1:1, the page's square.
        let tall = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let square = MadeUpArtwork.photo(
            size: ArtPhotos.size, art: SurfaceTile.PixelRect(x: 170, y: 195, width: 260, height: 260))
        let ranked = try await candidates([tall, square], width: 0.6, height: 0.6)
        #expect(ranked.allSatisfy { $0.finding.whole == nil })
        #expect(ranked.map(\.pageIndex) == [1, 0])

        // With no size, the larger fill ranks first.
        #expect(try await candidates([square, tall]).map(\.pageIndex) == [1, 0])
    }

    @Test func alreadyTheArtRanksAfterAFoundCropAndBeforeARoomShot() async throws {
        let room = MadeUpArtwork.roomShot(size: (width: 640, height: 480))
        let poster = MadeUpArtwork.poster(size: (width: 400, height: 500))
        let art = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let ranked = try await candidates([room, poster, art])
        #expect(ranked.map(\.finding.whole) == [nil, .alreadyTheArt, .noPlainMargin])
        #expect(ranked.map(\.pageIndex) == [2, 1, 0])
    }

    @Test func tiesKeepPageOrder() async throws {
        let room = MadeUpArtwork.roomShot(size: (width: 640, height: 480))
        let art = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let ranked = try await candidates([room, art, room, art])
        #expect(ranked.map(\.pageIndex) == [1, 3, 0, 2])

        // The order is the ranking's, whatever order the candidates come in.
        #expect(ArtPhotoRanking.order(ranked.reversed(), width: nil, height: nil).map(\.pageIndex) == [1, 3, 0, 2])
    }
}
