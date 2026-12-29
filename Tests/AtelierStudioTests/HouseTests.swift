import AtelierCore
import Foundation
import Synchronization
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
            guard case HouseError.store(.newerSchemaVersion(let file, _, _)) = error else { return false }
            // It is not a file to put back from a backup (decision 1987).
            return file == "house.json" && HouseFileProblem(error).words.contains("Update Drawing Room")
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

    /// Two writers of `house.json` at once, one adding rooms and the other renaming the house and moving rooms, lose
    /// nothing: every room is listed and the last name stands (decision 472). Without the lock, a read-modify-write
    /// that overlaps another writes back a manifest without the other's change.
    @Test func twoConcurrentWritersLoseNothing() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        let rounds = 12
        let failures = Mutex<[String]>([])
        DispatchQueue.concurrentPerform(iterations: 2) { writer in
            for round in 0..<rounds {
                do {
                    if writer == 0 {
                        try house.addRoom(room, name: "Room \(round)")
                    } else {
                        try house.rename(to: "Name \(round)")
                        if let first = try house.manifest().rooms.first { try house.moveRoom(first, to: .max) }
                    }
                } catch {
                    failures.withLock { $0.append(String(describing: error)) }
                }
            }
        }
        #expect(failures.withLock { $0 }.isEmpty)
        let manifest = try house.manifest()
        #expect(manifest.name == "Name \(rounds - 1)")
        #expect(Set(manifest.rooms) == Set((0..<rounds).map { "room-\($0)" }))
        #expect(manifest.rooms.count == rounds)
    }

    /// A writer waits while another holds `<house>/.lock`, and writes once it is released (decision 472).
    @Test func aWriterWaitsForTheHouseLock() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
        let room = try fixtureCatalog.room("living-rect")
        let descriptor = open(house.lockURL.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        try #require(descriptor >= 0)
        defer { close(descriptor) }
        try #require(flock(descriptor, LOCK_EX) == 0)

        let finished = DispatchSemaphore(value: 0)
        let result = AddResult()
        // A thread of its own, not the shared pool: on a busy runner a pooled block can wait unscheduled past the
        // timeout below, which read as the lock never being released.
        let writer = Thread {
            let added = Result { () throws(HouseError) in try house.addRoom(room, name: "Den") }
            result.value.withLock { $0 = added }
            finished.signal()
        }
        writer.start()
        #expect(finished.wait(timeout: .now() + .milliseconds(300)) == .timedOut)
        #expect(try house.manifest().rooms.isEmpty)
        flock(descriptor, LOCK_UN)
        #expect(finished.wait(timeout: .now() + .seconds(30)) == .success)
        #expect(try result.value.withLock { $0 }?.get().slug == "den")
        #expect(try house.manifest().rooms == ["den"])
    }

    /// What the waiting writer's `addRoom` returned, shared with the test.
    private final class AddResult: Sendable {
        let value = Mutex<Result<HouseRoom, HouseError>?>(nil)
    }
}
