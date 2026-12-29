import Foundation
import Synchronization
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// `PieceCapture` and the stand-in processor over made-up folders: placeholder photos of a few bytes and a made-up
/// model starting with the zip signature, never a real capture (decision 427).
final class PieceCaptureTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func folder(_ path: String) throws -> URL {
        let url = directory.appending(path: path, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func photos(_ count: Int, in folder: URL, extension ext: String = "HEIC") throws {
        for index in 0..<count {
            try Data([1, 2, 3]).write(to: folder.appending(path: String(format: "IMG_%04d.%@", index, ext)))
        }
    }

    private func model(at url: URL) throws {
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
    }

    /// A made-up `.objcap`: `images/`, `models/<name>.usdz`, `Settings.json` and `checkpoint/`.
    private func objectCapture(_ name: String, photoCount: Int = 12, withModel: Bool = true) throws -> URL {
        let package = try folder("\(name).objcap")
        try photos(photoCount, in: try folder("\(name).objcap/images"))
        _ = try folder("\(name).objcap/checkpoint")
        try Data("{}".utf8).write(to: package.appending(path: "Settings.json"))
        if withModel {
            try model(at: try folder("\(name).objcap/models").appending(path: "\(name).usdz"))
        }
        return package
    }

    @Test func anObjectCaptureIsReadWithItsPhotosAndThePhonesModel() throws {
        let package = try objectCapture("Made-up Chair")
        let source = try PieceCapture.read(package)
        #expect(source.photoCount == 12)
        #expect(source.images?.lastPathComponent == "images")
        #expect(source.phoneModel?.lastPathComponent == "Made-up Chair.usdz")
        #expect(source.displayName == "Made-up Chair")
    }

    @Test func anObjectCaptureWithoutAModelHasNoFallback() throws {
        let source = try PieceCapture.read(try objectCapture("Bare", withModel: false))
        #expect(source.phoneModel == nil)
    }

    @Test func aFolderOfPhotosIsReadAsPhotos() throws {
        let folder = try folder("Made-up photos")
        try photos(14, in: folder, extension: "jpg")
        try Data([1]).write(to: folder.appending(path: "notes.txt"))
        try Data([1]).write(to: folder.appending(path: ".hidden.jpg"))
        #expect(try PieceCapture.read(folder) == .photos(folder: folder.resolvingSymlinksInPath(), photoCount: 14))
    }

    @Test func aModelIsUsedAsItIs() throws {
        let url = directory.appending(path: "made-up.usdz")
        try model(at: url)
        #expect(try PieceCapture.read(url) == .model(url.resolvingSymlinksInPath()))
    }

    /// One photo is not enough here, and the owner is told where it is (decision 2071).
    @Test func onePhotoIsSentToTheProductPage() {
        let photo = PieceCaptureError.notACapture("Chair.HEIC").description
        #expect(photo.contains("Add from Product Page…") && photo.hasSuffix("Your Photo…."))
        #expect(
            PieceCaptureError.notACapture("notes.txt").description
                == "notes.txt is not an object capture, a folder of photos or a .usdz model.")
    }

    @Test func otherThingsAreRefusedWithASentence() throws {
        let text = directory.appending(path: "notes.txt")
        try Data("x".utf8).write(to: text)
        #expect(throws: PieceCaptureError.notACapture("notes.txt")) { try PieceCapture.read(text) }
        let empty = try folder("Empty")
        #expect(throws: PieceCaptureError.notACapture("Empty")) { try PieceCapture.read(empty) }
        let few = try folder("Few")
        try photos(3, in: few)
        #expect(throws: PieceCaptureError.tooFewPhotos("Few", 3)) { try PieceCapture.read(few) }
        let noImages = try folder("Broken.objcap")
        #expect(throws: PieceCaptureError.noImages("Broken.objcap")) { try PieceCapture.read(noImages) }
        let fake = directory.appending(path: "fake.usdz")
        try Data("not a zip".utf8).write(to: fake)
        #expect(throws: (any Error).self) { try PieceCapture.read(fake) }
        let missing = directory.appending(path: "missing.objcap")
        #expect(throws: (any Error).self) { try PieceCapture.read(missing) }
    }

    @Test func realityComposersFolderIsInICloudDrive() {
        let home = URL(filePath: "/Users/made-up", directoryHint: .isDirectory)
        #expect(
            PieceCapture.realityComposerFolder(home: home).path(percentEncoded: false)
                == "/Users/made-up/Library/Mobile Documents/com~apple~CloudDocs/Reality Composer/")
    }

    @Test func theStandInCopiesThePhonesModelToEachLevel() async throws {
        let source = try PieceCapture.read(try objectCapture("Made-up Chair"))
        let outputs: [CaptureDetail: URL] = [
            .medium: directory.appending(path: "medium.usdz"), .full: directory.appending(path: "full.usdz"),
        ]
        let processor = StandInCaptureProcessor(.done)
        let fractions = Mutex<[Double]>([])
        let result = try await processor.process(images: try #require(source.images), outputs: outputs) { progress in
            fractions.withLock { $0.append(progress.fraction) }
        }
        #expect(result.models == outputs)
        #expect(result.skippedPhotos == 2)
        #expect(fractions.withLock { $0 }.last == 1)
        #expect(FileManager.default.fileExists(atPath: outputs[.full]!.path))
        #expect(processor.callCount == 1)
    }

    @Test func theStandInFailsCancelsAndRefusesAsAsked() async throws {
        let images = try folder("images")
        let outputs: [CaptureDetail: URL] = [.medium: directory.appending(path: "medium.usdz")]
        await #expect(throws: CaptureProcessingError.unsupported) {
            try await StandInCaptureProcessor(.unsupported).process(images: images, outputs: outputs) { _ in }
        }
        await #expect(throws: CaptureProcessingError.failed("Too few of the photos could be aligned.")) {
            try await StandInCaptureProcessor(.failing).process(images: images, outputs: outputs) { _ in }
        }
        let task = Task {
            try await StandInCaptureProcessor(.processing).process(images: images, outputs: outputs) { _ in }
        }
        task.cancel()
        await #expect(throws: CaptureProcessingError.canceled) { try await task.value }
    }
}
