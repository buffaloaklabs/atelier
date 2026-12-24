import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A preparer for the wall art tests (decision 1196): each source's bytes as they are, with the stand-in coder's
/// header's size, or 0 × 0 when the bytes have no such header, and `fileExtension`. A missing file is unreadable.
struct PassThroughPreparer: SurfaceImagePreparing {
    var fileExtension: SurfaceImage.FileExtension = .png

    func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
        let bytes: Data
        switch source {
        case .file(let url):
            do {
                bytes = try Data(contentsOf: url)
            } catch {
                throw .unreadable(name: source.displayName, reason: "it is missing")
            }
        case .data(let data, _):
            bytes = data
        }
        let image = StandInSwatchImageCoder().decode(bytes)
        return PreparedSurfaceImage(
            bytes: bytes, fileExtension: fileExtension, pixelWidth: image?.width ?? 0,
            pixelHeight: image?.height ?? 0)
    }
}

/// Made-up wall art photos for the reader's and the ranking's tests, encoded with the stand-in coder.
enum ArtPhotos {
    static let size = (width: 600, height: 650)
    static let art = SurfaceTile.PixelRect(x: 150, y: 100, width: 300, height: 450)

    static func encoded(_ image: SwatchImage) -> Data {
        StandInSwatchImageCoder().png(image)!
    }

    static func reader(fileExtension: SurfaceImage.FileExtension = .png) -> ArtImageReader {
        ArtImageReader(preparer: PassThroughPreparer(fileExtension: fileExtension), coder: StandInSwatchImageCoder())
    }

    /// A fresh folder under the temporary directory, removed by the caller.
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "art-photos-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func write(_ data: Data, named name: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }
}

/// Reading a photo of wall art into a candidate, and cropping it to the bytes to store (decision 1196).
struct ArtImageReaderTests {
    @Test func aPhotoOnAPlainMarginIsFound() async throws {
        let image = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art, frame: 12)
        let result = await ArtPhotos.reader().candidate(
            from: .data(ArtPhotos.encoded(image), name: "Harbor Print.png"), pageIndex: 3)
        let candidate = try result.get()
        #expect(candidate.finding.whole == nil)
        #expect(abs(candidate.finding.crop.x - ArtPhotos.art.x) <= 2)
        #expect(abs(candidate.finding.crop.width - ArtPhotos.art.width) <= 4)
        #expect(candidate.name == "Harbor Print")
        #expect(candidate.pageIndex == 3)
        #expect(candidate.prepared.pixelWidth == 600 && candidate.prepared.pixelHeight == 650)
    }

    @Test func notAnImageIsRefusedInWords() async {
        let result = await ArtPhotos.reader().candidate(
            from: .data(Data("<html><body>Not found</body></html>".utf8), name: "print.png"))
        #expect(result == .failure(.notAnImage(name: "print.png")))
        if case .failure(let error) = result {
            #expect(error.description.contains("print.png"))
        }
    }

    @Test func unreadableFilesAreSkipped() async throws {
        let folder = try ArtPhotos.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let files = [
            try ArtPhotos.write(Data("<html><body>Blocked</body></html>".utf8), named: "page.png", in: folder),
            try ArtPhotos.write(Data(), named: "empty.png", in: folder),
            folder.appending(path: "missing.png"),
            try ArtPhotos.write(ArtPhotos.encoded(good), named: "good.png", in: folder),
        ]
        let candidates = await ArtPhotos.reader().candidates(files: files, width: nil, height: nil)
        #expect(candidates.count == 1)
        #expect(candidates.first?.name == "good")
        #expect(candidates.first?.pageIndex == 3)
    }

    @Test func aWholeCropStoresThePreparedBytesUnchanged() async throws {
        let image = MadeUpArtwork.poster(size: (width: 400, height: 500))
        let reader = ArtPhotos.reader()
        let candidate = try await reader.candidate(from: .data(ArtPhotos.encoded(image), name: "poster.png")).get()
        let whole = SurfaceTile.PixelRect(x: 0, y: 0, width: 400, height: 500)
        #expect(try reader.cropped(candidate, to: whole).get() == candidate.prepared)
    }

    @Test func aCropIsReencodedInItsFormat() async throws {
        let image = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let crop = SurfaceTile.PixelRect(x: 140, y: 90, width: 320, height: 470)
        let reader = ArtPhotos.reader()
        let candidate = try await reader.candidate(from: .data(ArtPhotos.encoded(image), name: "print.png")).get()
        let stored = try reader.cropped(candidate, to: crop).get()
        #expect(StandInSwatchImageCoder().decode(stored.bytes) == image.cropped(crop))
        #expect(stored.fileExtension == .png)
        #expect(stored.pixelWidth == 320 && stored.pixelHeight == 470)

        let jpegReader = ArtPhotos.reader(fileExtension: .jpg)
        let jpegCandidate = try await jpegReader.candidate(from: .data(ArtPhotos.encoded(image), name: "print.jpg"))
            .get()
        let jpegStored = try jpegReader.cropped(jpegCandidate, to: crop).get()
        #expect(jpegStored.fileExtension == .jpg)
        #expect(StandInSwatchImageCoder().decode(jpegStored.bytes) == image.cropped(crop))
    }

    /// A coder that records which encoder each crop went through, over the stand-in's format.
    final class RecordingCoder: SwatchImageCoding {
        private let calls = Mutex<[String]>([])
        var encoded: [String] { calls.withLock { $0 } }

        func decode(_ data: Data) -> SwatchImage? { StandInSwatchImageCoder().decode(data) }

        func png(_ image: SwatchImage) -> Data? {
            calls.withLock { $0.append("png") }
            return StandInSwatchImageCoder().png(image)
        }

        func jpeg(_ image: SwatchImage) -> Data? {
            calls.withLock { $0.append("jpeg") }
            return StandInSwatchImageCoder().jpeg(image)
        }
    }

    /// A crop of a JPEG photo is encoded by `jpeg(_:)`, never `png(_:)`, and a PNG's by `png(_:)` (decision 1196),
    /// which the stand-in coder, writing one format for both, cannot tell apart.
    @Test func aJpegCropIsEncodedAsAJpeg() async throws {
        let image = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let crop = SurfaceTile.PixelRect(x: 140, y: 90, width: 320, height: 470)
        for (fileExtension, expected) in [(SurfaceImage.FileExtension.jpg, "jpeg"), (.png, "png")] {
            let coder = RecordingCoder()
            let reader = ArtImageReader(preparer: PassThroughPreparer(fileExtension: fileExtension), coder: coder)
            let candidate = try await reader.candidate(from: .data(ArtPhotos.encoded(image), name: "print")).get()
            let stored = try reader.cropped(candidate, to: crop).get()
            #expect(stored.fileExtension == fileExtension)
            #expect(coder.encoded == [expected])
        }
    }

    @Test func aCropOutsideTheImageIsClampedNeverRefusedOrCrashed() async throws {
        let image = MadeUpArtwork.photo(size: ArtPhotos.size, art: ArtPhotos.art)
        let reader = ArtPhotos.reader()
        let candidate = try await reader.candidate(from: .data(ArtPhotos.encoded(image), name: "print.png")).get()

        // Reaching past every border: the whole image, its bytes unchanged.
        let past = SurfaceTile.PixelRect(x: -50, y: -40, width: 10_000, height: 10_000)
        #expect(try reader.cropped(candidate, to: past).get() == candidate.prepared)

        // Reaching past two borders: the part inside.
        let corner = SurfaceTile.PixelRect(x: 500, y: 550, width: 300, height: 300)
        let inside = try reader.cropped(candidate, to: corner).get()
        #expect(inside.pixelWidth == 100 && inside.pixelHeight == 100)
        #expect(StandInSwatchImageCoder().decode(inside.bytes) == image.cropped(corner))

        // Wholly outside, or empty: the whole image rather than nothing.
        for rect in [
            SurfaceTile.PixelRect(x: 900, y: 900, width: 50, height: 50),
            SurfaceTile.PixelRect(x: 10, y: 10, width: 0, height: -5),
        ] {
            #expect(try reader.cropped(candidate, to: rect).get() == candidate.prepared)
        }
    }
}
