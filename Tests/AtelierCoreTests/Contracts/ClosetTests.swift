import Foundation
import Testing

@testable import AtelierCore

/// A room's closets behind its walls, `Room` version 10 (decision 1310).
struct ClosetTests {
    @Test(arguments: fixtureRoomsWithoutClosets)
    func aRoomWithoutClosetsEncodesAsBefore(name: String) throws {
        let data = try Data(contentsOf: FixtureCatalog(root: fixturesRoot).roomURL(name))
        let room = try ContractCoding.decoder.decode(Room.self, from: data)
        #expect(room.closets == nil)
        let encoded = try ContractCoding.encoder.encode(room)
        let again = try ContractCoding.encoder.encode(try ContractCoding.decoder.decode(Room.self, from: encoded))
        #expect(encoded == again)
        let object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        #expect(object?["closets"] == nil)
        // `dining-cabinets` is at a later version for its cabinets alone.
        let version = try room.validated().schemaVersion
        #expect(name == "dining-cabinets" ? version == Room.cabinetrySchemaVersion : version < 10)
    }

    @Test func aRoomWithClosetsIsVersionTenAndAnOlderReaderRefusesIt() throws {
        let room = ClosetSamples.hallWithCloset()
        #expect(Room.currentSchemaVersion == Room.closetFeaturesSchemaVersion)
        #expect(room.lowestSchemaVersion == 10 && room.schemaVersion == 10)
        var without = room
        without.closets = nil
        #expect(without.lowestSchemaVersion == 1)
        #expect(without.lowestSchemaVersion == ClosetSamples.hall().lowestSchemaVersion)
        #expect(try without.validated().schemaVersion == without.lowestSchemaVersion)
        #expect(
            Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], closets: [ClosetSamples.hallCloset()]) == 10)

        var newer = room
        newer.schemaVersion = Room.currentSchemaVersion + 1
        let issues = newer.normalized().issues
        #expect(
            issues.contains {
                $0.path == "/schemaVersion" && $0.problem.contains("newer than version \(Room.currentSchemaVersion)")
            })
        #expect(throws: ValidationError.self) { _ = try newer.validated() }
    }

    @Test func aClosetRoundTrips() throws {
        let full = Closet(
            id: "closet-2", name: "Made-up linen closet",
            outline: [Vec2(x: 6.12, z: 0), Vec2(x: 7, z: 0), Vec2(x: 7, z: 1), Vec2(x: 6.12, z: 1)],
            ceilingHeight: 2.3, openingIDs: ["door-6"], origin: .detected, sourceUID: "made-up.00000042")
        let data = try ContractCoding.encoder.encode(full)
        #expect(try ContractCoding.decoder.decode(Closet.self, from: data) == full)

        let bare = ClosetSamples.hallCloset()
        let bareData = try ContractCoding.encoder.encode(bare)
        #expect(try ContractCoding.decoder.decode(Closet.self, from: bareData) == bare)
        let object = try #require(try JSONSerialization.jsonObject(with: bareData) as? [String: Any])
        #expect(Set(object.keys) == ["id", "outline", "ceilingHeight", "openingIDs"])
    }

    @Test func sizeIsAlongAndAcrossTheDoorsWall() throws {
        let room = ClosetSamples.hallWithCloset()
        let closet = try #require(room.closets?.first)
        let size = try #require(closet.size(in: room))
        #expect(abs(size.along - 3.0) < 1e-9)
        #expect(abs(size.across - 2.0) < 1e-9)
        #expect(abs(closet.area - 6.0) < 1e-9)
        let clockwise = Closet(
            id: "closet-1", outline: closet.outline.reversed(), ceilingHeight: 2.44, openingIDs: ["door-6"])
        #expect(abs(clockwise.area - 6.0) < 1e-9)
        #expect(ClosetSamples.hallCloset(openingIDs: ["door-99"]).size(in: room) == nil)
        #expect(room.closet("closet-1") == closet)
        #expect(room.closet(behind: "door-7") == closet)
        #expect(room.closet(behind: "door-1") == nil)
    }

    @Test func nextClosetIDSkipsEveryUsedID() {
        // `Samples.room` already has a closet door whose ID is `closet-1` (decision 1311).
        #expect(Samples.room.nextClosetID == "closet-2")
        #expect(ClosetSamples.hall().nextClosetID == "closet-1")
        var room = ClosetSamples.hallWithCloset()
        #expect(room.nextClosetID == "closet-2")
        room.fixedFeatures = [
            FixedFeature(
                id: "closet-2", kind: .radiator,
                footprint: OrientedBox(center: Vec2(x: 3, z: 0.2), width: 1, depth: 0.2, yawDegrees: 0),
                height: 0.6, blocksFloor: true)
        ]
        #expect(room.nextClosetID == "closet-3")
    }

    @Test func everyRoomTransformKeepsClosets() throws {
        let room = ClosetSamples.hallWithCloset()
        let closets = try #require(room.closets)
        #expect(try room.answering(.ceilingHeight(2.5)).closets == closets)
        #expect(try room.answering(.confirmWall(wallID: "wall-1")).closets == closets)
        #expect(try room.answering(.surfaces(nil)).closets == closets)
        #expect(room.normalized().room.closets == closets)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Hall.atelier"), name: "Hall", room: room)
        #expect(try store.room().closets == closets)
        let answer = RoomAnswer.ceilingHeight(2.5)
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: Samples.date, variant: "main", roomAnswer: answer, actor: .user))
        let stored = try store.room()
        #expect(stored.closets == closets)
        #expect(stored.schemaVersion == 10)
    }

    @Test func theSchemaAcceptsAClosetRoom() throws {
        let data = try ContractCoding.encoder.encode(ClosetSamples.hallWithCloset())
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)

        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var closets = try #require(object["closets"] as? [[String: Any]])
        closets[0].removeValue(forKey: "openingIDs")
        object["closets"] = closets
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(
            !JSONSchemaValidator.validate(broken, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
    }
}
