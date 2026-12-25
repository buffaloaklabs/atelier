import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Each test builds the fixture house in a temporary folder of its own.
final class HouseMoveTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Every regular file under `root`, by its path relative to `root`.
    private func files(under root: URL) -> [String: Data] {
        var found: [String: Data] = [:]
        let base = root.resolvingSymlinksInPath().path + "/"
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let relative = String(url.resolvingSymlinksInPath().path.dropFirst(base.count))
            found[relative] = FileManager.default.contents(atPath: url.path)
        }
        return found
    }

    @Test func moveCopiesAndVerifiesEveryFile() throws {
        let destination = directory.appending(path: "iCloud/Shared House")
        let before = files(under: house.url)
        let moved = try HouseMove.move(house, to: destination)
        #expect(moved.url == destination)
        #expect(files(under: destination) == before)
        #expect(!before.isEmpty)
        #expect(try House.open(at: destination).rooms().map(\.slug) == house.rooms().map(\.slug))
        // The old folder is left as it was, for the owner to delete.
        #expect(files(under: house.url) == before)
        // No temporary folder is left beside the destination.
        let siblings = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        #expect(siblings == ["Shared House"])
    }

    /// The images folder is part of the house and moves with it, byte for byte (decision 822).
    @Test func moveCarriesTheImagesFolder() throws {
        let bytes = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4])
        let image = try SurfaceImageLibrary(house: house).store(
            PreparedSurfaceImage(bytes: bytes, fileExtension: .png, pixelWidth: 2, pixelHeight: 2))
        let destination = directory.appending(path: "Moved House")
        let moved = try HouseMove.move(house, to: destination)
        let file = try SurfaceImageLibrary(house: moved).fileURL(for: image).get()
        #expect(try Data(contentsOf: file) == bytes)
    }

    @Test func moveIntoAnEmptyFolderUsesIt() throws {
        let destination = directory.appending(path: "Empty")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data().write(to: destination.appending(path: ".DS_Store"))
        // The house's own is not moved in over it.
        try Data([1]).write(to: house.url.appending(path: ".DS_Store"))
        let number = try destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        let moved = try HouseMove.move(house, to: destination)
        #expect(try moved.rooms().map(\.slug) == house.rooms().map(\.slug))
        // The chosen folder is kept, not replaced, so a share or tag on it stays (the review's I5).
        let after = try destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        #expect(number != nil && number?.isEqual(after) == true)
        #expect(try Data(contentsOf: destination.appending(path: ".DS_Store")).isEmpty)
        let siblings = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!siblings.contains { $0.contains(".moving-") })
    }

    /// A move that fails half way takes back what it had moved in, and `house.json` goes in last (decision 1568).
    @Test func aMoveThatFailsPartWayEmptiesTheFolder() throws {
        let destination = directory.appending(path: "Empty")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data().write(to: destination.appending(path: ".DS_Store"))
        var moved: [String] = []
        #expect {
            try HouseMove.move(self.house, to: destination) { from, to in
                if moved.count == 1 { throw CocoaError(.fileWriteFileExists) }
                try FileManager.default.moveItem(at: from, to: to)
                moved.append(to.lastPathComponent)
            }
        } throws: { error in
            guard case HouseMoveError.copyFailed = error else { return false }
            return true
        }
        #expect(moved.count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == [".DS_Store"])
        let siblings = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(!siblings.contains { $0.contains(".moving-") })
        moved = []
        let house = try HouseMove.move(house, to: destination) { from, to in
            try FileManager.default.moveItem(at: from, to: to)
            moved.append(to.lastPathComponent)
        }
        #expect(moved.last == "house.json")
        #expect(try house.rooms().map(\.slug) == self.house.rooms().map(\.slug))
    }

    @Test func moveRefusesANonEmptyDestination() throws {
        let destination = directory.appending(path: "Full")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: destination.appending(path: "notes.txt"))
        #expect(throws: HouseMoveError.destinationNotEmpty(path: destination.path)) {
            try HouseMove.move(house, to: destination)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path) == ["notes.txt"])
    }

    @Test func moveRefusesADestinationInsideTheHouse() throws {
        let inside = house.url.appending(path: "nested/house")
        #expect(throws: HouseMoveError.insideHouse) { try HouseMove.move(self.house, to: inside) }
        #expect(throws: HouseMoveError.insideHouse) { try HouseMove.move(self.house, to: self.house.url) }
        #expect(!FileManager.default.fileExists(atPath: house.url.appending(path: "nested").path))
    }
}
