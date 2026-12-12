import Foundation
import Testing

@testable import AtelierStudio

/// Each test keeps the setting in a defaults suite of its own, removed after, so no test reads or writes the app's.
final class HouseLocationTests {
    private let suite = "HouseLocationTests-\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let directory: URL

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suite))
        directory = try temporaryDirectory()
    }

    deinit {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: directory)
    }

    @Test func chosenFolderRoundTripsThroughDefaults() throws {
        let folder = directory.appending(path: "Shared House")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let location = HouseLocation(defaults: defaults)
        #expect(location.chosenURL == nil)
        try location.choose(folder)
        #expect(defaults.data(forKey: HouseLocation.bookmarkKey) != nil)
        let reread = HouseLocation(defaults: defaults)
        #expect(reread.chosenURL?.resolvingSymlinksInPath() == folder.resolvingSymlinksInPath())
        reread.clear()
        #expect(HouseLocation(defaults: defaults).chosenURL == nil)
    }

    @Test func aBookmarkThatNoLongerResolvesIsNil() throws {
        let folder = directory.appending(path: "Gone")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let location = HouseLocation(defaults: defaults)
        try location.choose(folder)
        try FileManager.default.removeItem(at: folder)
        #expect(location.chosenURL == nil)
        // A choice was made, so the launch says the folder is unavailable rather than open another house.
        #expect(location.hasChoice)
        defaults.set(Data("not a bookmark".utf8), forKey: HouseLocation.bookmarkKey)
        #expect(location.chosenURL == nil)
        #expect(location.hasChoice)
        location.clear()
        #expect(!location.hasChoice)
    }
}
