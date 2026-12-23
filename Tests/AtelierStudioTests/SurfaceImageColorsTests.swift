import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The mean colors of a house's stored images, by digest (decision 1270).
struct SurfaceImageColorsTests {
    private let coder = StandInSwatchImageCoder()

    /// A fresh folder under the temporary directory, removed by the caller.
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "image-colors-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func bytes(_ red: UInt8, _ green: UInt8, _ blue: UInt8) throws -> Data {
        let pixels: [UInt8] = (0..<16).flatMap { _ in [red, green, blue, UInt8(255)] }
        return try #require(coder.png(SwatchImage(width: 4, height: 4, rgba: pixels)))
    }

    /// `data` in `folder` under its digest's name, as the house's image library stores it.
    private func store(_ data: Data, as fileExtension: SurfaceImage.FileExtension, in folder: URL) throws
        -> SurfaceImage
    {
        let image = SurfaceImage(digest: SHA256Digest.hex(of: data), fileExtension: fileExtension)
        try data.write(to: folder.appending(path: image.fileName))
        return image
    }

    @Test func colorsSkipUnreadableFiles() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let green = try store(bytes(0x4F, 0x6B, 0x57), as: .png, in: folder)
        let brown = try store(bytes(0x5C, 0x40, 0x33), as: .jpg, in: folder)
        let garbage = try store(Data("not an image".utf8), as: .png, in: folder)
        let missing = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png)
        // A name in the folder that is a link, or a folder, is not a stored image.
        let linked = SurfaceImage(digest: String(repeating: "b", count: 64), fileExtension: .png)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: linked.fileName), withDestinationURL: folder.appending(path: green.fileName))
        let directory = SurfaceImage(digest: String(repeating: "c", count: 64), fileExtension: .png)
        try FileManager.default.createDirectory(
            at: folder.appending(path: directory.fileName), withIntermediateDirectories: false)

        let colors = SurfaceImageColors.colors(
            of: [green, garbage, missing, linked, directory, brown, green], in: folder, coder: coder)
        #expect(Set(colors.keys) == [green.digest, brown.digest])
        #expect(try #require(colors[green.digest]).deltaE2000(try #require(LabColor(srgbHex: "#4F6B57"))) < 0.5)
        #expect(try #require(colors[brown.digest]).deltaE2000(try #require(LabColor(srgbHex: "#5C4033"))) < 0.5)
        #expect(
            SurfaceImageColors.colors(of: [green], in: folder.appending(path: "no-such-folder"), coder: coder).isEmpty)
    }

    /// The digest comes from a room's or a layout's file, so one that is not a digest names no file.
    @Test func aDigestThatIsAPathReadsNothing() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let images = folder.appending(path: "images", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: false)
        try bytes(0x4F, 0x6B, 0x57).write(to: folder.appending(path: "outside.png"))
        try bytes(0x4F, 0x6B, 0x57).write(to: images.appending(path: "inside.png"))
        for digest in ["../outside", "inside", ""] {
            let image = SurfaceImage(digest: digest, fileExtension: .png)
            #expect(SurfaceImageColors.colors(of: [image], in: images, coder: coder).isEmpty, "\(digest)")
        }
    }
}
