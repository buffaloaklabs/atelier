import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `SurfaceImageLibrary`: images stored in the house's `images/` folder, named by their digest (decision 822).
final class SurfaceImageLibraryTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private var imagesURL: URL { directory.appending(path: "images") }

    private func prepared(_ bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3]) -> PreparedSurfaceImage {
        PreparedSurfaceImage(bytes: Data(bytes), fileExtension: .png, pixelWidth: 4, pixelHeight: 2)
    }

    private func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: imagesURL.path).sorted()
    }

    @Test func storeNamesTheFileByItsDigest() throws {
        let library = SurfaceImageLibrary(url: imagesURL)
        let image = try library.store(prepared())
        #expect(image.digest == SHA256Digest.hex(of: prepared().bytes))
        #expect(image.digest.count == 64)
        #expect(image.fileExtension == .png)
        #expect(image.quarterTurns == 0)
        #expect(try contents() == [image.fileName])
        #expect(try Data(contentsOf: imagesURL.appending(path: image.fileName)) == prepared().bytes)
        #expect(try library.fileURL(for: image).get() == imagesURL.appending(path: image.fileName))
    }

    @Test func theSameImageTwiceIsStoredOnce() throws {
        let library = SurfaceImageLibrary(url: imagesURL)
        let first = try library.store(prepared())
        let second = try library.store(prepared())
        #expect(first == second)
        #expect(try contents() == [first.fileName])
    }

    @Test func storeRunsInsideTheCoordinator() throws {
        let recording = RecordingCoordinator()
        let image = try SurfaceImageLibrary(url: imagesURL, coordinator: recording).store(prepared())
        #expect(recording.urls.withLock { $0 } == [imagesURL.appending(path: image.fileName)])

        let refusing = SurfaceImageLibrary(url: directory.appending(path: "other"), coordinator: RefusingCoordinator())
        #expect {
            try refusing.store(self.prepared())
        } throws: { error in
            guard case .unwritable = error as? SurfaceImageError else { return false }
            return true
        }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: refusing.url.path)) ?? []
        #expect(left.isEmpty)
    }

    @Test func fileURLRefusesALink() throws {
        let library = SurfaceImageLibrary(url: imagesURL)
        let image = try library.store(prepared())
        let elsewhere = directory.appending(path: "elsewhere.png")
        try prepared([9, 9]).bytes.write(to: elsewhere)
        let file = imagesURL.appending(path: image.fileName)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: elsewhere)
        #expect(library.fileURL(for: image) == .failure(.notAFile(fileName: image.fileName)))
    }

    @Test func fileURLReportsAMissingFile() {
        let image = SurfaceImage(digest: String(repeating: "0", count: 64), fileExtension: .jpg)
        let library = SurfaceImageLibrary(url: imagesURL)
        #expect(library.fileURL(for: image) == .failure(.missing(fileName: image.fileName)))
        #expect(
            SurfaceImageProblem.missing(fileName: image.fileName).description
                == "The image \(image.fileName) is not on this Mac yet.")
    }

    @Test func fileURLRefusesALinkedFolder() throws {
        let real = directory.appending(path: "real")
        let image = try SurfaceImageLibrary(url: real).store(prepared())
        try FileManager.default.createSymbolicLink(at: imagesURL, withDestinationURL: real)
        #expect(SurfaceImageLibrary(url: imagesURL).fileURL(for: image) == .failure(.notAFile(fileName: "images")))
    }

    @Test func aLibraryOfAHouseIsItsImagesFolder() throws {
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        #expect(SurfaceImageLibrary(house: house).url == house.url.appending(path: "images"))
    }

    @Test func errorsNameTheFile() {
        #expect(
            SurfaceImageError.notAnImage(name: "made-up-rug.png").description
                == "made-up-rug.png isn't an image Drawing Room can read.")
        #expect(SurfaceImageError.tooLarge(name: "big.tif", bytes: 300_000_000).description.contains("big.tif"))
        #expect(SurfaceImageError.unreadable(name: "x.png", reason: "gone").description.contains("x.png"))
    }

    @Test func theStandInGivesWhatItWasGiven() throws {
        let given = prepared()
        #expect(try StandInSurfaceImagePreparer(result: .success(given)).prepare(.data(Data(), name: nil)) == given)
        #expect(throws: SurfaceImageError.notAnImage(name: "a.txt")) {
            try StandInSurfaceImagePreparer(result: .failure(.notAnImage(name: "a.txt"))).prepare(
                .file(URL(filePath: "/a.txt")))
        }
    }
}

/// Records every URL a write was coordinated at.
private final class RecordingCoordinator: FileCoordinating {
    let urls = Mutex<[URL]>([])

    func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
        urls.withLock { $0.append(url) }
        try body(url)
    }
}

/// Refuses every write.
private struct RefusingCoordinator: FileCoordinating {
    struct Refused: Error {}

    func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
        throw Refused()
    }
}
