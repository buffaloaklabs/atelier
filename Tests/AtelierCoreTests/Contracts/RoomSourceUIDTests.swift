import Foundation
import Testing

@testable import AtelierCore

/// A room's own source ID, version 8 (decision 1040).
struct RoomSourceUIDTests {
    @Test(arguments: FixtureCatalog(root: fixturesRoot).rooms())
    func aRoomWithoutOneWritesNoKey(name: String) throws {
        let room = try FixtureCatalog(root: fixturesRoot).room(name).validated()
        #expect(room.sourceUID == nil)
        // `bedroom-closets` is version 10 for its closets alone, `dining-cabinets` later still for its cabinets.
        switch name {
        case "bedroom-closets": #expect(room.schemaVersion == 10)
        case "bedroom-closet-shelves": #expect(room.schemaVersion == Room.closetFeaturesSchemaVersion)
        case "dining-cabinets": #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
        default: #expect(room.schemaVersion < 8)
        }
        let object = try JSONSerialization.jsonObject(with: try ContractCoding.encoder.encode(room)) as? [String: Any]
        #expect(object?["sourceUID"] == nil)
    }

    @Test func aRoomWithOneIsVersionEightAndRoundTrips() throws {
        var room = Samples.room
        room.sourceUID = "0a1b2c3d.00000007"
        let validated = try room.validated()
        #expect(
            validated.schemaVersion == 8 && Room.currentSchemaVersion == Room.coveringMakeSchemaVersion)
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == validated)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
        var cleared = validated
        cleared.sourceUID = nil
        #expect(try cleared.validated().schemaVersion == 1)
        #expect(Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], sourceUID: "x") == 8)
    }

    @Test(arguments: ["", "   ", "\n"])
    func anEmptyOneIsReported(uid: String) {
        var room = Samples.room
        room.sourceUID = uid
        #expect(room.normalized().issues.contains { $0.path == "/sourceUID" })
    }

    @Test func aVersionSevenBuildRefusesIt() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        var room = Samples.room
        room.sourceUID = "made-up"
        let store = try ProjectStore.create(at: folder, name: "R", room: try room.validated())
        let data = try Data(contentsOf: folder.appending(path: "room.json"))
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "room.json", found: 8, supported: 7)) {
            _ = try store.decode(Room.self, from: data, file: "room.json", supported: 7)
        }
    }
}
