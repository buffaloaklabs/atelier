import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `House.removeRoom` (decisions 720 to 722): the room leaves `house.json` and its package goes to a stand-in Trash,
/// and a refused move lists the room again where it stood.
struct RoomDeletionTests {
    private func houseOfThree() throws -> (House, URL) {
        let directory = try temporaryDirectory()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        for name in ["A", "B", "C"] { try house.addRoom(room, name: name) }
        return (house, directory)
    }

    @Test func removingARoomUnlistsItAndMovesItsPackageToTheTrash() throws {
        let (house, directory) = try houseOfThree()
        defer { try? FileManager.default.removeItem(at: directory) }
        let trash = StandInTrash(folder: directory.appending(path: "Trash"))
        let moved = try house.removeRoom("b", trash: trash)
        #expect(try house.manifest().rooms == ["a", "c"])
        #expect(!FileManager.default.fileExists(atPath: house.url.appending(path: "b.atelier").path))
        #expect(moved == trash.folder.appending(path: "b.atelier"))
        #expect(FileManager.default.fileExists(atPath: trash.folder.appending(path: "b.atelier/project.json").path))
        #expect(throws: HouseError.unknownRoom(slug: "b")) { try house.store(forRoom: "b") }
    }

    @Test func aRefusedMoveListsTheRoomAgainWhereItStood() throws {
        let (house, directory) = try houseOfThree()
        defer { try? FileManager.default.removeItem(at: directory) }
        let trash = StandInTrash(folder: directory.appending(path: "Trash"), refusal: "The volume has no Trash.")
        #expect(throws: HouseError.trashFailed(slug: "b", reason: "The volume has no Trash.")) {
            try house.removeRoom("b", trash: trash)
        }
        #expect(try house.manifest().rooms == ["a", "b", "c"])
        #expect(try house.store(forRoom: "b").manifest().name == "B")
    }

    @Test func aRoomNotListedIsRefusedAndNothingMoves() throws {
        let (house, directory) = try houseOfThree()
        defer { try? FileManager.default.removeItem(at: directory) }
        let trash = StandInTrash(folder: directory.appending(path: "Trash"))
        #expect(throws: HouseError.unknownRoom(slug: "d")) { try house.removeRoom("d", trash: trash) }
        #expect(try house.manifest().rooms == ["a", "b", "c"])
        #expect(!FileManager.default.fileExists(atPath: trash.folder.path))
    }

    @Test func aRoomWhosePackageIsGoneIsOnlyUnlisted() throws {
        let (house, directory) = try houseOfThree()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.removeItem(at: house.url.appending(path: "c.atelier"))
        let trash = StandInTrash(folder: directory.appending(path: "Trash"), refusal: "never asked")
        #expect(try house.removeRoom("c", trash: trash) == nil)
        #expect(try house.manifest().rooms == ["a", "b"])
    }

    @Test func theConfirmationCountsTheLayouts() {
        #expect(RoomDeletionText.question(roomName: "Living room") == "Delete the room “Living room”?")
        let tail = " The room, with its layouts and history, moves to the Trash. This can't be undone in Drawing Room."
        #expect(RoomDeletionText.message(layoutCount: 1) == "It holds 1 layout." + tail)
        #expect(RoomDeletionText.message(layoutCount: 4) == "It holds 4 layouts." + tail)
        #expect(
            RoomDeletionText.message(layoutCount: nil)
                == "Its files can't be read, so its layouts can't be counted." + tail)
    }

    /// No test moves anything to the real Trash: no file under `Tests/` but this one names the live Trash.
    @Test func noTestTouchesTheRealTrash() throws {
        let testsRoot = repoRoot.appending(path: "Tests")
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "RoomDeletionTests.swift" else { continue }
            let text = try String(contentsOf: url, encoding: .utf8)
            for forbidden in ["SystemTrash" + "(", "trash" + "Item("] where text.contains(forbidden) {
                found.append("\(url.lastPathComponent): \(forbidden)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
