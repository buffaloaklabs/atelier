import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// The style photo library read from a made-up folder the test writes: tiny generated images, never photos
/// (decision 288).
final class StylePhotoLibraryTests {
    private let directory: URL
    private let folder: URL

    /// A 1×1 PNG.
    private static let pixel = Data(
        base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!

    init() throws {
        directory = try temporaryDirectory()
        folder = directory.appending(path: "style-photos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func image(_ name: String) throws {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try StylePhotoLibraryTests.pixel.write(to: url)
    }

    private func entry(
        _ profile: String, _ type: String, _ file: String, photographer: String? = "Ana Ruiz",
        sourcePage: String? = "https://unsplash.com/photos/abc", fetched: String? = "2026-12-04"
    ) -> [String: Any] {
        var entry: [String: Any] = [
            "profileID": profile, "roomType": type, "file": file, "license": "Unsplash License",
        ]
        if let photographer { entry["photographer"] = photographer }
        if let sourcePage { entry["sourcePage"] = sourcePage }
        if let fetched { entry["fetched"] = fetched }
        return entry
    }

    private func index(_ photos: [[String: Any]], schemaVersion: Int = 1) throws {
        let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": schemaVersion, "photos": photos])
        try data.write(to: folder.appending(path: "index.json"))
    }

    @Test func aMissingFolderOrIndexIsAnEmptyLibrary() throws {
        let missing = try StylePhotoLibrary.load(at: directory.appending(path: "nowhere"))
        #expect(missing.isEmpty)
        #expect(missing.problems.isEmpty)
        let noIndex = try StylePhotoLibrary.load(at: folder)
        #expect(noIndex.isEmpty)
    }

    @Test func theFolderIsInTheDataDirectory() {
        let url = StylePhotoLibrary.standardURL(environment: ["ATELIER_DATA_DIR": "/tmp/atelier-data"])
        #expect(url.path == "/tmp/atelier-data/style-photos")
    }

    @Test func photosAreChosenByProfileAndRoomTypeInIndexOrder() throws {
        for name in ["a.jpg", "b.jpg", "c.jpg", "d.jpg", "e.jpg", "nested/f.jpg"] { try image(name) }
        try index([
            entry("japandi", "bedroom", "a.jpg"),
            entry("japandi", "livingRoom", "b.jpg"),
            entry("japandi", "bedroom", "c.jpg", photographer: nil, sourcePage: nil, fetched: nil),
            entry("japandi", "bedroom", "d.jpg"),
            entry("japandi", "bedroom", "e.jpg"),
            entry("classical-symmetry", "bedroom", "nested/f.jpg"),
        ])
        let library = try StylePhotoLibrary.load(at: folder)
        #expect(library.problems.isEmpty)
        let selection = library.photos(profileID: "japandi", roomType: .bedroom)
        #expect(selection.photos.map(\.file) == ["a.jpg", "c.jpg", "d.jpg"])
        #expect(!selection.isFallback)
        #expect(selection.fallbackLabel == nil)
        #expect(selection.photos[0].credit == "Photo by Ana Ruiz, Unsplash License")
        #expect(selection.photos[0].sourcePage == URL(string: "https://unsplash.com/photos/abc"))
        #expect(selection.photos[0].fetched == "2026-12-04")
        #expect(selection.photos[1].credit == "Unsplash License")
        #expect(selection.photos[1].sourcePage == nil)
        #expect(selection.photos[0].url.lastPathComponent == "a.jpg")
        #expect(library.photos(profileID: "japandi", roomType: .bedroom, limit: 10).photos.count == 4)
        #expect(
            library.photos(profileID: "classical-symmetry", roomType: .bedroom).photos.map(\.file) == ["nested/f.jpg"])
        #expect(library.photos(profileID: "japandi", roomType: .homeOffice).photos.isEmpty)
    }

    @Test func otherAndUnsetRoomsShowTheLivingRoomsPhotosLabeled() throws {
        try image("living.jpg")
        try image("bed.jpg")
        try index([entry("japandi", "livingRoom", "living.jpg"), entry("japandi", "bedroom", "bed.jpg")])
        let library = try StylePhotoLibrary.load(at: folder)
        for type in [RoomType.other, .unspecified] {
            let selection = library.photos(profileID: "japandi", roomType: type)
            #expect(selection.photos.map(\.file) == ["living.jpg"])
            #expect(selection.isFallback)
            #expect(selection.roomType == .livingRoom)
            #expect(selection.fallbackLabel == "Living room photos")
        }
        #expect(!library.photos(profileID: "japandi", roomType: .livingRoom).isFallback)
    }

    @Test func aNewerSchemaVersionIsRefused() throws {
        try index([], schemaVersion: 2)
        #expect(throws: StylePhotoLibraryError.newerSchemaVersion(found: 2, supported: 1)) {
            try StylePhotoLibrary.load(at: folder)
        }
        let message = StylePhotoLibraryError.newerSchemaVersion(found: 2, supported: 1).description
        #expect(message.contains("index.json has schema version 2"))
    }

    @Test func aMalformedIndexIsUnreadable() throws {
        try Data("{\"schemaVersion\": 1, \"photos\": [{\"file\": 3}]}".utf8).write(
            to: folder.appending(path: "index.json"))
        #expect(throws: StylePhotoLibraryError.self) { try StylePhotoLibrary.load(at: folder) }
    }

    @Test func aMissingFileIsSkippedAndReported() throws {
        try image("here.jpg")
        try index([entry("japandi", "bedroom", "gone.jpg"), entry("japandi", "bedroom", "here.jpg")])
        let library = try StylePhotoLibrary.load(at: folder)
        #expect(library.photos.map(\.file) == ["here.jpg"])
        #expect(library.problems == [StylePhotoProblem(file: "gone.jpg", reason: .missing)])
    }

    @Test func aFileOutsideTheFolderIsRefused() throws {
        let outside = directory.appending(path: "secret.jpg")
        try StylePhotoLibraryTests.pixel.write(to: outside)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "link.jpg"), withDestinationURL: outside)
        try image("fine.jpg")
        try index([
            entry("japandi", "bedroom", "../secret.jpg"),
            entry("japandi", "bedroom", outside.path),
            entry("japandi", "bedroom", "link.jpg"),
            entry("japandi", "bedroom", "sub/../../secret.jpg"),
            entry("japandi", "bedroom", "fine.jpg"),
        ])
        let library = try StylePhotoLibrary.load(at: folder)
        #expect(library.photos.map(\.file) == ["fine.jpg"])
        #expect(library.problems.map(\.reason) == Array(repeating: .outsideLibrary, count: 4))
    }

    @Test func anUnknownRoomTypeIsSkippedAndReported() throws {
        try image("a.jpg")
        try index([entry("japandi", "kitchen", "a.jpg")])
        let library = try StylePhotoLibrary.load(at: folder)
        #expect(library.isEmpty)
        #expect(library.problems == [StylePhotoProblem(file: "a.jpg", reason: .unknownRoomType("kitchen"))])
    }

    @Test func onlyWebPagesAreKeptAsSources() throws {
        try image("a.jpg")
        try image("b.jpg")
        try index([
            entry("japandi", "bedroom", "a.jpg", sourcePage: "file:///etc/passwd"),
            entry("japandi", "bedroom", "b.jpg", sourcePage: "http://www.pexels.com/photo/1"),
        ])
        let photos = try StylePhotoLibrary.load(at: folder).photos
        #expect(photos[0].sourcePage == nil)
        #expect(photos[1].sourcePage?.host() == "www.pexels.com")
    }

    @Test func anIndexThatIsNotARegularFileIsRefused() throws {
        try FileManager.default.createDirectory(
            at: folder.appending(path: "index.json"), withIntermediateDirectories: false)
        #expect(throws: StylePhotoLibraryError.unreadable(reason: "index.json is not a regular file")) {
            try StylePhotoLibrary.load(at: folder)
        }
        try FileManager.default.removeItem(at: folder.appending(path: "index.json"))
        let elsewhere = directory.appending(path: "elsewhere.json")
        try Data(#"{"schemaVersion": 1, "photos": []}"#.utf8).write(to: elsewhere)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "index.json"), withDestinationURL: elsewhere)
        #expect(throws: StylePhotoLibraryError.unreadable(reason: "index.json is not a regular file")) {
            try StylePhotoLibrary.load(at: folder)
        }
        try FileManager.default.removeItem(at: folder.appending(path: "index.json"))
        #expect(mkfifo(folder.appending(path: "index.json").path, 0o644) == 0)
        #expect(throws: StylePhotoLibraryError.unreadable(reason: "index.json is not a regular file")) {
            try StylePhotoLibrary.load(at: folder)
        }
    }

    @Test func aSchemaVersionBelowOneIsRefused() throws {
        try index([], schemaVersion: 0)
        #expect(throws: StylePhotoLibraryError.unreadable(reason: "schemaVersion is 0; it must be at least 1")) {
            try StylePhotoLibrary.load(at: folder)
        }
    }

    @Test func aPhotoThatIsNotARegularFileIsSkipped() throws {
        #expect(mkfifo(folder.appending(path: "pipe.jpg").path, 0o644) == 0)
        try index([entry("japandi", "bedroom", "pipe.jpg")])
        let library = try StylePhotoLibrary.load(at: folder)
        #expect(library.isEmpty)
        #expect(library.problems == [StylePhotoProblem(file: "pipe.jpg", reason: .notARegularFile)])
    }

    @Test func aPhotosURLIsItsFileWithLinksResolved() throws {
        try image("real.jpg")
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "alias.jpg"), withDestinationURL: folder.appending(path: "real.jpg"))
        try index([entry("japandi", "bedroom", "alias.jpg")])
        let photo = try #require(try StylePhotoLibrary.load(at: folder).photos.first)
        #expect(photo.file == "alias.jpg")
        #expect(photo.url.lastPathComponent == "real.jpg")
        #expect(photo.url == folder.appending(path: "real.jpg").resolvingSymlinksInPath())
    }
}
