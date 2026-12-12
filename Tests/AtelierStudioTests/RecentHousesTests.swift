import Foundation
import Testing

@testable import AtelierStudio

/// Each test keeps the list in a defaults suite of its own, removed after, so no test reads or writes the app's.
final class RecentHousesTests {
    private let suite = "RecentHousesTests-\(UUID().uuidString)"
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

    /// A folder holding a made-up `house.json`.
    private func houseFolder(_ name: String) throws -> URL {
        let folder = directory.appending(path: name)
        _ = try House.openOrCreate(at: folder, name: name)
        return folder
    }

    private func paths(_ recent: RecentHouses) -> [String] {
        recent.entries.map { URL(filePath: $0.path).lastPathComponent }
    }

    @Test func mostRecentComesFirst() throws {
        let recent = RecentHouses(defaults: defaults)
        #expect(recent.entries.isEmpty)
        try recent.add(try houseFolder("A"), name: "Alpha")
        try recent.add(try houseFolder("B"), name: nil)
        #expect(paths(recent) == ["B", "A"])
        #expect(recent.entries.map(\.name) == ["B", "Alpha"])
        let available = recent.entries.allSatisfy { $0.isAvailable }
        #expect(available)
    }

    @Test func aFolderAddedAgainMovesToTheFrontOnce() throws {
        let recent = RecentHouses(defaults: defaults)
        let a = try houseFolder("A")
        try recent.add(a, name: "Alpha")
        try recent.add(try houseFolder("B"), name: "Beta")
        // The same folder by another spelling of its path.
        try recent.add(a.appending(path: "x").deletingLastPathComponent().resolvingSymlinksInPath(), name: "Alpha 2")
        #expect(paths(recent) == ["A", "B"])
        #expect(recent.entries.first?.name == "Alpha 2")
    }

    @Test func theListKeepsFive() throws {
        let recent = RecentHouses(defaults: defaults)
        for name in ["A", "B", "C", "D", "E", "F"] { try recent.add(try houseFolder(name), name: name) }
        #expect(paths(recent) == ["F", "E", "D", "C", "B"])
        #expect(RecentHouses.limit == 5)
    }

    @Test func clearEmptiesTheListAndKeepsTheCurrentHouse() throws {
        let location = HouseLocation(defaults: defaults)
        let a = try houseFolder("A")
        try location.choose(a)
        let recent = RecentHouses(defaults: defaults)
        try recent.add(a, name: "Alpha")
        recent.clear()
        #expect(recent.entries.isEmpty)
        #expect(location.chosenURL?.resolvingSymlinksInPath() == a.resolvingSymlinksInPath())
        // Cleared is not "never kept": a later launch does not migrate the choice back.
        recent.migrate()
        #expect(recent.entries.isEmpty)
    }

    @Test func theChosenFolderIsMigratedOnce() throws {
        let location = HouseLocation(defaults: defaults)
        let a = try houseFolder("A")
        try location.choose(a)
        let recent = RecentHouses(defaults: defaults)
        recent.migrate()
        #expect(paths(recent) == ["A"])
        #expect(recent.entries.first?.name == "A")
        try recent.add(try houseFolder("B"), name: "Beta")
        recent.migrate()
        #expect(paths(recent) == ["B", "A"])
    }

    @Test func noChoiceMigratesToAnEmptyList() {
        let recent = RecentHouses(defaults: defaults)
        recent.migrate()
        #expect(defaults.object(forKey: RecentHouses.key) != nil)
        #expect(recent.entries.isEmpty)
    }

    @Test func aMissingFolderStaysListedAndMarked() throws {
        let recent = RecentHouses(defaults: defaults)
        let gone = try houseFolder("Gone")
        try recent.add(gone, name: "Gone House")
        try recent.add(try houseFolder("Here"), name: "Here")
        try FileManager.default.removeItem(at: gone)
        let entries = recent.entries
        #expect(entries.count == 2)
        let missing = try #require(entries.last)
        #expect(missing.name == "Gone House")
        #expect(!missing.isAvailable)
        #expect(missing.unavailableReason == RecentHouse.folderMissing)
        #expect(URL(filePath: missing.path).lastPathComponent == "Gone")
    }

    @Test func aFolderWithoutAHouseIsMarked() throws {
        let recent = RecentHouses(defaults: defaults)
        let folder = try houseFolder("Emptied")
        try recent.add(folder, name: "Emptied")
        try FileManager.default.removeItem(at: folder.appending(path: "house.json"))
        let entry = try #require(recent.entries.first)
        #expect(!entry.isAvailable)
        #expect(entry.unavailableReason == RecentHouse.notAHouse)
    }

    @Test func aMovedFolderIsFollowed() throws {
        let recent = RecentHouses(defaults: defaults)
        let before = try houseFolder("Before")
        try recent.add(before, name: "Ours")
        let after = directory.appending(path: "After")
        try FileManager.default.moveItem(at: before, to: after)
        let entry = try #require(recent.entries.first)
        #expect(entry.isAvailable)
        #expect(URL(filePath: entry.path).lastPathComponent == "After")
    }
}
