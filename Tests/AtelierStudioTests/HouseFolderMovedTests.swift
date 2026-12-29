import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A house whose folder is moved or renamed in Finder while it is open (decision 1936): nothing is written at the old
/// place, and the refusal says how to open the house again.
final class HouseFolderMovedTests {
    private let directory: URL
    private let house: House
    private let renamed: URL

    init() throws {
        directory = try temporaryDirectory()
        house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        renamed = directory.appending(path: "Our House")
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private var moved: HouseError { .folderMoved(path: house.url.path) }

    private func rename() throws { try FileManager.default.moveItem(at: house.url, to: renamed) }

    private func expectNothingAtTheOldPlace() {
        #expect(!FileManager.default.fileExists(atPath: house.url.path))
    }

    private func draft(_ name: String = "Harbor Sofa") -> PieceDraft {
        PieceDraft(
            name: name, maker: "Made-up Maker", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.9, height: 0.8))
    }

    private func model() throws -> URL {
        let url = directory.appending(path: "sofa.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private func image() -> PreparedSurfaceImage {
        PreparedSurfaceImage(
            bytes: Data([0x89, 0x50, 0x4E, 0x47, 1]), fileExtension: .png, pixelWidth: 4, pixelHeight: 2)
    }

    private func plan() throws -> URL {
        let plan = directory.appending(path: "export")
        try SyntheticMagicPlanExport.row(of: [try fixtureCatalog.room("living-rect").validated()]).write(to: plan)
        return plan
    }

    private func run(_ library: DesignRunLibrary) -> DesignRunRecord {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        return DesignRunRecord(
            id: library.newID(kind: .design, at: date), kind: .design, room: "living-rect",
            brief: DesignBrief(
                text: "Movies.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
            model: "made-up:model", path: .intent, profileIDs: [nil], startedAt: date)
    }

    @Test func theWordsSayWhatToDo() {
        #expect(moved.description.contains("was moved or renamed"))
        #expect(moved.description.contains("Open House Folder…"))
        // Not the advice for a full disk.
        #expect(HouseFileProblem(saving: moved).words == moved.description)
        #expect(HouseFileProblem(saving: PieceCatalogError.house(moved)).words == moved.description)
    }

    @Test func noPieceOrModelIsWritten() throws {
        let catalog = PieceCatalog(house: house)
        let piece = try catalog.add(draft())
        let source = try model()
        try rename()
        #expect(throws: PieceCatalogError.house(moved)) { try catalog.add(self.draft("Second Sofa")) }
        #expect(throws: PieceCatalogError.house(moved)) { try catalog.setStatus(.owned, of: piece.id) }
        #expect(throws: PieceCatalogError.house(moved)) { try catalog.attachModel(from: source, to: piece.id) }
        #expect(throws: PieceCatalogError.house(moved)) { try catalog.attachFullModel(from: source, to: piece.id) }
        #expect(throws: PieceCatalogError.house(moved)) { try catalog.remove(piece.id) }
        expectNothingAtTheOldPlace()
        #expect(try PieceCatalog(house: House.open(at: renamed)).pieces() == [piece])
    }

    @Test func noImageImportOrRunIsWritten() throws {
        let plan = try plan()
        let runs = DesignRunLibrary(house: house)
        let record = run(runs)
        try rename()
        #expect(throws: SurfaceImageError.house(moved)) {
            try SurfaceImageLibrary(house: self.house).store(self.image())
        }
        #expect(throws: ImportLibraryError.house(moved)) { try ImportLibrary(house: self.house).create(from: plan) }
        #expect(throws: DesignRunLibraryError.unwritable(moved.description)) { try runs.save(record) }
        expectNothingAtTheOldPlace()
    }

    @Test func noFolderRoomOrMoveIsMade() throws {
        try rename()
        #expect(throws: moved) { try self.house.createFolder(["exports", "living-rect"]) }
        #expect(throws: moved) { try self.house.rename(to: "Another") }
        #expect(throws: moved) {
            try self.house.addRoom(try fixtureCatalog.room("living-rect").validated(), name: "Living")
        }
        let destination = directory.appending(path: "Shared/House")
        #expect(throws: HouseMoveError.copyFailed(path: destination.path, reason: moved.description)) {
            try HouseMove.move(self.house, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().path))
        expectNothingAtTheOldPlace()
    }

    /// Something else at the old place is not the house: an empty folder there is left empty.
    @Test func anotherFolderAtTheOldPlaceIsLeftAlone() throws {
        try rename()
        try FileManager.default.createDirectory(at: house.url, withIntermediateDirectories: false)
        #expect(throws: PieceCatalogError.house(moved)) { try PieceCatalog(house: self.house).add(self.draft()) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: house.url.path).isEmpty)
    }

    /// Every folder is still made in a new, empty house, and in one just moved.
    @Test func aNewHouseAndAMovedOneTakeEverything() throws {
        let plan = try plan()
        let source = try model()
        let destination = directory.appending(path: "Shared/House")
        let copy = try HouseMove.move(house, to: destination)
        for (index, place) in [house, copy].enumerated() {
            let catalog = PieceCatalog(house: place)
            let piece = try catalog.add(draft("Sofa \(index)"))
            try catalog.attachModel(from: source, to: piece.id)
            _ = try SurfaceImageLibrary(house: place).store(image())
            let imports = ImportLibrary(house: place)
            let record = try imports.create(from: plan, at: Date(timeIntervalSince1970: 1_790_000_000))
            #expect(try imports.record(record.id) == record)
            let runs = DesignRunLibrary(house: place)
            try runs.save(run(runs))
            try place.createFolder(["exports", "living-rect"])
            try place.createFolder(["exports", "living-rect"])
            var isDirectory: ObjCBool = false
            let folder = place.url.appending(path: "exports/living-rect")
            #expect(FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory))
            #expect(isDirectory.boolValue)
        }
    }
}
