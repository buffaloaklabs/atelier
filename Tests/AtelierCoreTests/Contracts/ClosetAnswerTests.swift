import Foundation
import Testing

@testable import AtelierCore

/// The three closet answers, `addCloset`, `setCloset` and `removeCloset`, and their history line (decision 1312).
struct ClosetAnswerTests {
    /// The hall without its two closet doors: wall-2 is bare.
    private static func bareHall() -> Room {
        var room = ClosetSamples.hall()
        room.openings.removeAll { ["door-6", "door-7"].contains($0.id) }
        return room
    }

    @Test func addClosetNamesItAndConvertsItsDoors() throws {
        let hall = ClosetSamples.hall()
        let answered = try hall.answering(.addCloset(ClosetSamples.hallCloset(id: "ignored"), door: nil))
        let closet = try #require(answered.closets?.first)
        #expect(answered.closets?.count == 1)
        #expect(closet.id == hall.nextClosetID)
        #expect(closet.id == "closet-1")
        #expect(closet.openingIDs == ["door-6", "door-7"])
        for id in ["door-6", "door-7"] {
            let opening = try #require(answered.opening(id))
            #expect(opening.kind == .closetDoor)
            #expect(opening.origin == .annotated)
            #expect(opening.swing == hall.opening(id)?.swing)
        }
        #expect(answered.opening("door-1")?.kind == .door)
        #expect(answered.schemaVersion == 10)

        // A window is never a closet door, and an unknown opening is refused.
        var withWindow = hall
        withWindow.openings.append(
            Opening(
                id: "window-1", kind: .window, wallID: "wall-1", offset: 2.0, width: 1.0, sillHeight: 0.9,
                height: 1.2))
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            _ = try withWindow.answering(
                .addCloset(ClosetSamples.hallCloset(openingIDs: ["window-1"]), door: nil))
        }
        #expect(throws: RoomAnswerError.unknownElement("door-99")) {
            _ = try hall.answering(.addCloset(ClosetSamples.hallCloset(openingIDs: ["door-99"]), door: nil))
        }
    }

    @Test func addClosetWithADoorAddsBoth() throws {
        let hall = Self.bareHall()
        let door = NewClosetDoor(wallID: "wall-2", offset: 1.0, width: 0.8, height: RoomAnswer.standardDoorHeight)
        let answered = try hall.answering(.addCloset(ClosetSamples.hallCloset(openingIDs: []), door: door))
        let added = try #require(answered.opening("closetDoor-1"))
        #expect(added.kind == .closetDoor)
        #expect(added.wallID == "wall-2")
        #expect(added.offset == 1.0 && added.width == 0.8 && added.height == RoomAnswer.standardDoorHeight)
        #expect(added.sillHeight == 0)
        #expect(added.origin == .annotated)
        #expect(answered.closets?.first?.openingIDs == ["closetDoor-1"])

        // Its numbers are checked as `addWayIn` checks them.
        #expect(throws: RoomAnswerError.badLength("width")) {
            _ = try hall.answering(
                .addCloset(
                    ClosetSamples.hallCloset(openingIDs: []),
                    door: NewClosetDoor(wallID: "wall-2", offset: 1.0, width: 0, height: 2.0)))
        }
        #expect(throws: RoomAnswerError.unknownElement("wall-9")) {
            _ = try hall.answering(
                .addCloset(
                    ClosetSamples.hallCloset(openingIDs: []),
                    door: NewClosetDoor(wallID: "wall-9", offset: 1.0, width: 0.8, height: 2.0)))
        }
    }

    @Test func theMainEntryCannotBecomeAClosetDoor() throws {
        var hall = ClosetSamples.hall()
        hall.mainEntryID = "door-6"
        #expect(throws: RoomAnswerError.closetDoorAsMainEntry(openingID: "door-6")) {
            _ = try hall.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        }
    }

    @Test func attachingEveryDoorLeavesTheGap() throws {
        var hall = ClosetSamples.hall()
        hall.openings.removeAll { $0.id == "door-1" }
        let answered = try hall.answering(.addCloset(ClosetSamples.hallCloset(), door: nil))
        #expect(answered.closets?.count == 1)
        #expect(answered.annotationGaps.contains(.noDoorOrPassage))
    }

    @Test func anAnswerThatLeavesAnInvalidClosetIsRefused() throws {
        let hall = ClosetSamples.hall()
        // Drawn a meter into the room.
        let inside = Closet(
            id: "closet-1",
            outline: [Vec2(x: 5.0, z: 0), Vec2(x: 7.0, z: 0), Vec2(x: 7.0, z: 3), Vec2(x: 5.0, z: 3)],
            ceilingHeight: 2.44, openingIDs: ["door-6"])
        do {
            _ = try hall.answering(.addCloset(inside, door: nil))
            Issue.record("An invalid closet was accepted.")
        } catch {
            guard case .invalid(let issues) = error else {
                Issue.record("Expected .invalid, got \(error)")
                return
            }
            #expect(issues.first?.path.hasPrefix("/closets/0") == true)
        }
    }

    @Test func theSameSourceTwiceIsRefused() throws {
        var hall = ClosetSamples.hall()
        hall.openings.append(
            Opening(
                id: "door-8", kind: .door, wallID: "wall-1", offset: 2.0, width: 0.8, sillHeight: 0, height: 2.03))
        var first = ClosetSamples.hallCloset()
        first.sourceUID = "0a1b2c3d.00000009"
        let answered = try hall.answering(.addCloset(first, door: nil))
        var second = Closet(
            id: "closet-2",
            outline: [Vec2(x: 2.0, z: 3.12), Vec2(x: 3.0, z: 3.12), Vec2(x: 3.0, z: 4.0), Vec2(x: 2.0, z: 4.0)],
            ceilingHeight: 2.44, openingIDs: ["door-8"])
        second.sourceUID = "0a1b2c3d.00000009"
        #expect(throws: RoomAnswerError.closetAlreadyAttached(sourceUID: "0a1b2c3d.00000009", closetID: "closet-1")) {
            _ = try answered.answering(.addCloset(second, door: nil))
        }
        second.sourceUID = nil
        let both = try answered.answering(.addCloset(second, door: nil))
        #expect(both.closets?.map(\.id) == ["closet-1", "closet-2"])
    }

    @Test func setClosetMakesItAnnotatedAndKeepsItsSource() throws {
        var room = ClosetSamples.hallWithCloset()
        room.closets?[0].origin = .detected
        room.closets?[0].sourceUID = "0a1b2c3d.00000009"
        room = try room.validated()
        var changed = ClosetSamples.hallCloset(openingIDs: ["door-6"])
        changed.name = "Made-up linen closet"
        changed.outline = [Vec2(x: 6.12, z: 0), Vec2(x: 7.12, z: 0), Vec2(x: 7.12, z: 3), Vec2(x: 6.12, z: 3)]
        changed.origin = .detected
        changed.sourceUID = "something-else"
        let answered = try room.answering(.setCloset(changed))
        let closet = try #require(answered.closet("closet-1"))
        #expect(closet.name == "Made-up linen closet")
        #expect(closet.openingIDs == ["door-6"])
        #expect(closet.origin == .annotated)
        #expect(closet.sourceUID == "0a1b2c3d.00000009")
        // The door it no longer names stays a closet door.
        #expect(answered.opening("door-7")?.kind == .closetDoor)

        // A named door becomes a closet door.
        var hall = ClosetSamples.hall()
        hall.closets = [ClosetSamples.hallCloset(openingIDs: ["door-6"])]
        hall.openings[1].kind = .closetDoor
        hall = try hall.validated()
        let both = try hall.answering(.setCloset(ClosetSamples.hallCloset()))
        #expect(both.opening("door-7")?.kind == .closetDoor)
        #expect(both.opening("door-7")?.origin == .annotated)
    }

    @Test func setClosetOfAnUnknownIDIsRefused() throws {
        let room = ClosetSamples.hallWithCloset()
        #expect(throws: RoomAnswerError.unknownElement("closet-2")) {
            _ = try room.answering(.setCloset(ClosetSamples.hallCloset(id: "closet-2")))
        }
        #expect(throws: RoomAnswerError.unknownElement("closet-1")) {
            _ = try ClosetSamples.hall().answering(.setCloset(ClosetSamples.hallCloset()))
        }
    }

    @Test func removeClosetKeepsItsDoorsAndLowersTheVersion() throws {
        let room = ClosetSamples.hallWithCloset()
        #expect(room.schemaVersion == 10)
        let answered = try room.answering(.removeCloset(closetID: "closet-1"))
        #expect(answered.closets == nil)
        #expect(answered.opening("door-6")?.kind == .closetDoor)
        #expect(answered.opening("door-7")?.kind == .closetDoor)
        #expect(answered.schemaVersion < 10)
        #expect(answered.schemaVersion == answered.lowestSchemaVersion)
        #expect(throws: RoomAnswerError.unknownElement("closet-1")) {
            _ = try answered.answering(.removeCloset(closetID: "closet-1"))
        }
    }

    @Test func closetAnswersRoundTripAndTakeTheClosetHistoryVersion() throws {
        #expect(HistoryEntry.closetSchemaVersion == 16)
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.closetSchemaVersion < HistoryEntry.currentSchemaVersion)
        #expect(HistoryEntry.ignoredFindingsSchemaVersion == 17)
        let door = NewClosetDoor(wallID: "wall-2", offset: 1.0, width: 0.8, height: RoomAnswer.standardDoorHeight)
        let answers: [(RoomAnswer, Set<String>)] = [
            (.addCloset(ClosetSamples.hallCloset(), door: door), ["type", "closet", "door"]),
            (.addCloset(ClosetSamples.hallCloset(openingIDs: []), door: door), ["type", "closet", "door"]),
            (.addCloset(ClosetSamples.hallCloset(), door: nil), ["type", "closet"]),
            (.setCloset(ClosetSamples.hallCloset()), ["type", "closet"]),
            (.removeCloset(closetID: "closet-1"), ["type", "closetID"]),
        ]
        for (answer, keys) in answers {
            let data = try ContractCoding.encoder.encode(answer)
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(object.keys) == keys)
            #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions
                )
                .isEmpty)
            #expect(HistoryEntry.schemaVersion(for: answer) == HistoryEntry.closetSchemaVersion)
            let line = HistoryEntry(
                timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", roomAnswer: answer, actor: .user
            )
            #expect(line.schemaVersion == 16)
            let lineData = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: lineData) == line)
            #expect(
                JSONSchemaValidator.validate(
                    lineData, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                ).isEmpty)
        }
        let removeJSON = String(
            decoding: try ContractCoding.encoder.encode(RoomAnswer.removeCloset(closetID: "closet-1")), as: UTF8.self)
        #expect(removeJSON.contains("\"type\" : \"removeCloset\""))
        #expect(removeJSON.contains("\"closetID\" : \"closet-1\""))

        // A line one version newer than this build reads is refused.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Hall.atelier"), name: "Made-up hall", room: Samples.room)
        var line = HistoryEntry(
            timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main",
            roomAnswer: .removeCloset(closetID: "closet-1"), actor: .user)
        try store.append(line)
        #expect(try store.history() == [line])
        line.schemaVersion = HistoryEntry.currentSchemaVersion + 1
        try store.append(line)
        #expect(
            throws: ProjectStoreError.newerSchemaVersion(
                file: "history.jsonl line 2", found: HistoryEntry.currentSchemaVersion + 1,
                supported: HistoryEntry.currentSchemaVersion)
        ) {
            try store.history()
        }
    }
}
