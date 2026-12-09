import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct HouseTests {
    @Test func openOrCreateMakesAnEmptyHouse() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Elm Street")
        #expect(try house.manifest() == HouseManifest(name: "Elm Street", rooms: []))
        #expect(try house.rooms().isEmpty)
        let again = try House.openOrCreate(at: directory.appending(path: "house"), name: "Other")
        #expect(try again.manifest().name == "Elm Street")
    }

    @Test func addRoomCreatesAPackageAndListsIt() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        let added = try house.addRoom(room, name: "Living Room")
        #expect(added.slug == "living-room" && added.problem == nil)
        #expect(added.name == "Living Room")
        #expect(
            FileManager.default.fileExists(atPath: house.url.appending(path: "living-room.atelier/project.json").path))
        let again = try house.addRoom(room, name: "Living Room")
        #expect(again.slug == "living-room-2")
        #expect(try house.manifest().rooms == ["living-room", "living-room-2"])
        #expect(try house.store(forRoom: "living-room").room() == room)
    }

    @Test func aSlugIsLatinAndPlain() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        #expect(try house.addRoom(room, name: "Café / Den").slug == "cafe-den")
        #expect(try house.addRoom(room, name: "!!!").slug == "room")
        #expect(try house.addRoom(room, name: String(repeating: "a", count: 100)).slug.count == 80)
    }

    @Test func renameTrimsTheNameAndKeepsTheRooms() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "My House")
        let room = try fixtureCatalog.room("living-rect")
        for name in ["A", "B"] { try house.addRoom(room, name: name) }
        #expect(try house.rename(to: "  Elm Street\n") == "Elm Street")
        #expect(try house.manifest() == HouseManifest(name: "Elm Street", rooms: ["a", "b"]))
        #expect(try House.open(at: house.url).manifest().name == "Elm Street")
    }

    @Test func renameRefusesAnEmptyName() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "My House")
        let before = try Data(contentsOf: house.manifestURL)
        for name in ["", "   ", "\n\t "] {
            #expect(throws: HouseError.emptyName) { try house.rename(to: name) }
        }
        #expect(try Data(contentsOf: house.manifestURL) == before)
    }

    @Test func moveRoomReorders() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        for name in ["A", "B", "C"] { try house.addRoom(room, name: name) }
        try house.moveRoom("c", to: 0)
        #expect(try house.manifest().rooms == ["c", "a", "b"])
        try house.moveRoom("c", to: 2)
        #expect(try house.manifest().rooms == ["a", "b", "c"])
        #expect(try house.rooms().map(\.slug) == ["a", "b", "c"])
        #expect(throws: HouseError.unknownRoom(slug: "d")) { try house.moveRoom("d", to: 0) }
    }

    @Test func aBrokenPackageIsListedWithItsProblem() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        try house.addRoom(room, name: "Living")
        try house.addRoom(room, name: "Den")
        try FileManager.default.removeItem(at: house.url.appending(path: "living.atelier/project.json"))
        let rooms = try house.rooms()
        #expect(rooms.map(\.slug) == ["living", "den"])
        #expect(rooms[0].problem != nil && rooms[0].name == "living")
        #expect(rooms[1].problem == nil && rooms[1].name == "Den")
    }

    @Test func openRefusesAMissingHouse() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: HouseError.self) { try House.open(at: directory.appending(path: "none")) }
    }

    @Test func openRefusesANewerSchemaVersion() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let newer = HouseManifest(schemaVersion: HouseManifest.currentSchemaVersion + 1, name: "H", rooms: [])
        try ContractCoding.encoder.encode(newer).write(to: house.url.appending(path: "house.json"))
        #expect {
            try House.open(at: house.url)
        } throws: { error in
            guard case HouseError.invalid(let file, let reason) = error else { return false }
            return file == "house.json" && reason.contains("newer")
        }
    }

    @Test func storeRefusesAnUnknownRoom() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        #expect(throws: HouseError.unknownRoom(slug: "nope")) { try house.store(forRoom: "nope") }
    }

    @Test func standardURLIsUnderTheDataDirectory() {
        #expect(House.standardURL(environment: ["ATELIER_DATA_DIR": "/tmp/a"]).path == "/tmp/a/house")
    }
}
