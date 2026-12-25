import Foundation
import Testing

@testable import AtelierCore

/// A door, closet door or passage changed into another of the three by a `door` answer, keeping its ID (decision 862).
struct OpeningKindAnswerTests {
    private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// `living-narrow`: `door-1` (hinged, the main entry), `window-1` and `passage-1`.
    private func livingNarrow() throws -> Room {
        try FixtureCatalog().room("living-narrow").validated()
    }

    // MARK: Applying

    @Test func aDoorBecomesAPassageWithoutItsSwing() throws {
        var room = try livingNarrow()
        room.mainEntryID = nil
        let answered = try room.answering(.door(openingID: "door-1", kind: .passage, swing: nil))
        let opening = try #require(answered.opening("door-1"))
        #expect(opening.kind == .passage && opening.swing == nil && opening.origin == .annotated)
        #expect(answered.openings.map(\.id) == room.openings.map(\.id))
        #expect(answered.schemaVersion == room.schemaVersion)
    }

    @Test func theMainEntryMayBecomeAPassage() throws {
        let answered = try livingNarrow().answering(.door(openingID: "door-1", kind: .passage, swing: nil))
        #expect(answered.mainEntryID == "door-1" && answered.opening("door-1")?.kind == .passage)
    }

    @Test func aPassageBecomesADoorOnlyWithASwing() throws {
        let room = try livingNarrow()
        #expect(throws: RoomAnswerError.doorNeedsSwing(openingID: "passage-1")) {
            try room.answering(.door(openingID: "passage-1", kind: .door, swing: nil))
        }
        #expect(throws: RoomAnswerError.hingedNeedsHingeAndDirection(openingID: "passage-1")) {
            try room.answering(
                .door(openingID: "passage-1", kind: .door, swing: DoorSwing(style: .hinged, direction: .inward)))
        }
        let answered = try room.answering(.door(openingID: "passage-1", kind: .door, swing: hinged))
        let opening = try #require(answered.opening("passage-1"))
        #expect(opening.kind == .door && opening.swing == hinged && opening.origin == .annotated)
        #expect(!answered.annotationGaps.contains(.doorWithoutSwing(openingID: "passage-1")))
    }

    @Test func aPassageBecomesAClosetDoorOrAPairOfDoors() throws {
        let room = try livingNarrow()
        let closet = try room.answering(
            .door(openingID: "passage-1", kind: .closetDoor, swing: DoorSwing(style: .sliding)))
        #expect(closet.opening("passage-1")?.kind == .closetDoor)
        let pair = DoorSwing(style: .hinged, direction: .inward, leaves: .pair)
        let french = try room.answering(.door(openingID: "passage-1", kind: .door, swing: pair))
        #expect(french.opening("passage-1")?.swing == pair && french.schemaVersion == 5)
        // And back: the last pair gone, the room's version falls again (decision 860).
        let back = try french.answering(.door(openingID: "passage-1", kind: .passage, swing: nil))
        #expect(back.opening("passage-1")?.swing == nil && back.schemaVersion == room.schemaVersion)
    }

    @Test func aPassageCannotBeGivenASwing() throws {
        #expect(throws: RoomAnswerError.passageHasNoSwing(openingID: "door-1")) {
            try livingNarrow().answering(.door(openingID: "door-1", kind: .passage, swing: hinged))
        }
    }

    @Test func windowsStayWindowsAndNothingBecomesOne() throws {
        let room = try livingNarrow()
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            try room.answering(.door(openingID: "window-1", kind: .passage, swing: nil))
        }
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            try room.answering(.door(openingID: "window-1", kind: .door, swing: hinged))
        }
        #expect(throws: RoomAnswerError.wrongKind(id: "passage-1", kind: "window")) {
            try room.answering(.door(openingID: "passage-1", kind: .window, swing: nil))
        }
    }

    @Test func theChosenMainEntryCannotBecomeAClosetDoor() throws {
        let room = try livingNarrow()
        let error = RoomAnswerError.closetDoorAsMainEntry(openingID: "door-1")
        #expect(throws: error) {
            try room.answering(.door(openingID: "door-1", kind: .closetDoor, swing: hinged))
        }
        #expect(error.description.contains("choose another main entry first"))
        // A main entry left to the default moves on by itself.
        var unchosen = room
        unchosen.mainEntryID = nil
        let answered = try unchosen.answering(.door(openingID: "door-1", kind: .closetDoor, swing: hinged))
        #expect(answered.opening("door-1")?.kind == .closetDoor && answered.mainEntryID == nil)
    }

    // MARK: Coding and history

    @Test func aPassageAnswerEncodesWithoutASwingAndMatchesTheSchema() throws {
        let answers: [RoomAnswer] = [
            .door(openingID: "door-1", kind: .passage, swing: nil),
            .door(openingID: "passage-1", kind: .door, swing: hinged),
            .door(openingID: "passage-1", kind: .closetDoor, swing: DoorSwing(style: .bifold)),
        ]
        for answer in answers {
            let data = try ContractCoding.encoder.encode(answer)
            let text = String(decoding: data, as: UTF8.self)
            #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
            let issues = JSONSchemaValidator.validate(
                data, against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues.isEmpty, "\(text): \(issues)")
        }
        let passage = String(
            decoding: try ContractCoding.encoder.encode(
                RoomAnswer.door(openingID: "door-1", kind: .passage, swing: nil)),
            as: UTF8.self)
        #expect(!passage.contains("swing"), "\(passage)")
    }

    @Test func theSchemaRefusesAPassageWithASwingAndADoorWithout() throws {
        for json in [
            #"{"type": "door", "openingID": "door-1", "kind": "passage", "swing": {"style": "sliding"}}"#,
            #"{"type": "door", "openingID": "door-1", "kind": "door"}"#,
        ] {
            let issues = JSONSchemaValidator.validate(
                Data(json.utf8), against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(!issues.isEmpty, "\(json)")
        }
    }

    @Test func onlyAPassageAnswerLineIsVersionNine() throws {
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.passageAnswerSchemaVersion <= HistoryEntry.currentSchemaVersion)
        #expect(HistoryEntry.schemaVersion(for: .door(openingID: "door-1", kind: .passage, swing: nil)) == 9)
        #expect(HistoryEntry.schemaVersion(for: .door(openingID: "passage-1", kind: .door, swing: hinged)) == 4)
        #expect(
            HistoryEntry.schemaVersion(
                for: .door(
                    openingID: "passage-1", kind: .door,
                    swing: DoorSwing(style: .hinged, direction: .inward, leaves: .pair))) == 8)
    }

    @Test func anOldDoorAnswerLineDecodesUnchanged() throws {
        let line = #"""
            {"actor": "user", "roomAnswer": {"kind": "door", "openingID": "door-1", "swing": {"direction": "inward", \#
            "hinge": "nearStart", "style": "hinged"}, "type": "door"}, "schemaVersion": 4, \#
            "timestamp": "2026-12-05T12:00:00.000Z", "variant": "main"}
            """#
        let entry = try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(line.utf8))
        #expect(entry.schemaVersion == 4)
        #expect(entry.roomAnswer == .door(openingID: "door-1", kind: .door, swing: hinged))
        let again = try ContractCoding.encoder.encode(entry)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: again) == entry)
    }

    @Test func aStoreReadingVersionEightRefusesAPassageLineAsNewer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = try FixtureCatalog()
        var unchosen = try livingNarrow()
        unchosen.mainEntryID = nil
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living", room: unchosen)
        try store.save(layout: catalog.layout(room: "living-narrow", variant: "good"), variant: "main")
        unchosen = try store.room()
        let answer = RoomAnswer.door(openingID: "door-1", kind: .passage, swing: nil)
        try store.replaceRoom(
            with: try unchosen.answering(answer), expecting: unchosen,
            recording: HistoryEntry(timestamp: date, variant: "main", roomAnswer: answer, actor: .user))
        let lines = try store.history()
        #expect(lines.last?.schemaVersion == 9 && lines.last?.roomAnswer == answer)

        let text = try String(contentsOf: store.url.appendingPathComponent("history.jsonl"), encoding: .utf8)
        let last = try #require(text.split(separator: "\n").last)
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "history.jsonl", found: 9, supported: 8)) {
            _ = try store.decode(HistoryEntry.self, from: Data(last.utf8), file: "history.jsonl", supported: 8)
        }
    }

    // MARK: Layouts

    /// Layout validation reads an opening by its ID, never its kind, so no kind change can make `replaceRoom` refuse
    /// `layoutInvalidated`; a layout whose zone faces the opening stays valid.
    @Test func aKindChangeKeepsEveryLayoutValid() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = try FixtureCatalog()
        let room = try livingNarrow()
        var layout = try catalog.layout(room: "living-narrow", variant: "good")
        layout.zones[1].focalPoint = .opening(id: "passage-1")
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living", room: room)
        try store.save(layout: layout, variant: "main")
        let answer = RoomAnswer.door(openingID: "passage-1", kind: .closetDoor, swing: DoorSwing(style: .pocket))
        let answered = try room.answering(answer)
        try store.replaceRoom(
            with: answered, expecting: room,
            recording: HistoryEntry(timestamp: date, variant: "main", roomAnswer: answer, actor: .user))
        #expect(try store.room().opening("passage-1")?.kind == .closetDoor)
        #expect(try store.layout(variant: "main").zones[1].focalPoint == .opening(id: "passage-1"))
    }
}
