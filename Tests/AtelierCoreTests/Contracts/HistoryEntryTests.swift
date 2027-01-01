import Foundation
import Testing

@testable import AtelierCore

/// A history line's version and the owner's request it may carry: a `setZonePurpose` line and a line with a request
/// are version 14 (decisions 1201 and 1202), and every other line is written as before.
struct HistoryEntryTests {
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    @Test func aSetZonePurposeLineIsFourteen() throws {
        #expect(HistoryEntry.conversationSchemaVersion == 14)
        let operation = EditOperation.setZonePurpose(zoneID: "media", purpose: .reading)
        #expect(HistoryEntry.schemaVersion(for: operation) == 14)
        let line = HistoryEntry(timestamp: Self.date, variant: "main", operation: operation, actor: .user)
        #expect(line.schemaVersion == 14)
        let data = try ContractCoding.encoder.encode(line)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
        let text = String(decoding: data, as: UTF8.self)
        #expect(text.contains("\"type\" : \"setZonePurpose\""))
        #expect(text.contains("\"zoneID\" : \"media\""))
        #expect(text.contains("\"purpose\" : \"reading\""))
        #expect(
            JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
            )
            .isEmpty)
    }

    @Test func aLineWithARequestIsFourteenAndRoundTrips() throws {
        let request = EditRequestRecord(
            words: "Make the sofa a bit narrower",
            requested: .swap(itemID: "sofa-1", constraint: "something narrower"))
        let line = HistoryEntry(
            timestamp: Self.date, variant: "main", operation: .move(itemID: "sofa-1", position: Vec2(x: 1.5, z: 2)),
            actor: .user, request: request)
        #expect(line.schemaVersion == 14)
        #expect(line.request == request)
        let data = try ContractCoding.encoder.encode(line)
        let decoded = try ContractCoding.decoder.decode(HistoryEntry.self, from: data)
        #expect(decoded == line)
        #expect(decoded.request?.requested == .swap(itemID: "sofa-1", constraint: "something narrower"))
        #expect(
            JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
            )
            .isEmpty)
        // A request on a line whose operation needs a later version than 14 would keep that version; none does yet,
        // so a line with a request is never below 14.
        let surfacesLine = HistoryEntry(
            timestamp: Self.date, variant: "main", operation: .setSurfaces(nil), actor: .user, request: request)
        #expect(surfacesLine.schemaVersion == 14)
    }

    @Test func aLineWithoutARequestEncodesAsBefore() throws {
        let line = HistoryEntry(
            timestamp: Self.date, variant: "main", operation: .move(itemID: "sofa-1", position: Vec2(x: 1.5, z: 2)),
            actor: .user)
        #expect(line.schemaVersion == 1)
        #expect(line.request == nil)
        let expected = """
            {
              "actor" : "user",
              "operation" : {
                "itemID" : "sofa-1",
                "position" : {
                  "x" : 1.5,
                  "z" : 2
                },
                "type" : "move"
              },
              "schemaVersion" : 1,
              "timestamp" : "2026-09-21T14:13:20.000Z",
              "variant" : "main"
            }
            """
        #expect(String(decoding: try ContractCoding.encoder.encode(line), as: UTF8.self) == expected)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(expected.utf8)) == line)
    }

    /// `reversal` is written only when there is one and raises no version, on an edit's line and a room type's; a line
    /// without it has the bytes it had before the field, and a value this build does not know reads as none (decision
    /// 1773).
    @Test func aReversalRaisesNoVersion() throws {
        func text(_ line: HistoryEntry) throws -> String {
            String(decoding: try ContractCoding.encoder.encode(line), as: UTF8.self)
        }
        let kind = RoomTypeChange(from: .bedroom, to: .livingRoom)
        for reversal in HistoryEntry.Reversal.allCases {
            let pairs = [
                (
                    HistoryEntry(
                        timestamp: Self.date, variant: "main", operation: .lock(itemID: "a"), actor: .user,
                        reversal: reversal),
                    HistoryEntry(
                        timestamp: Self.date, variant: "main", operation: .lock(itemID: "a"), actor: .user)
                ),
                (
                    HistoryEntry(
                        timestamp: Self.date, variant: "main", roomType: kind, actor: .user, reversal: reversal),
                    HistoryEntry(timestamp: Self.date, variant: "main", roomType: kind, actor: .user)
                ),
            ]
            for (marked, plain) in pairs {
                #expect(marked.schemaVersion == plain.schemaVersion)
                let field = "  \"reversal\" : \"\(reversal.rawValue)\",\n"
                let written = try text(marked)
                #expect(written.contains(field))
                #expect(try text(plain) == written.replacingOccurrences(of: field, with: ""))
                #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(written.utf8)) == marked)
                #expect(
                    JSONSchemaValidator.validate(
                        Data(written.utf8), against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                    )
                    .isEmpty)
                for unknown in ["\"rewind\"", "7", "{\"type\":\"undo\"}", "null"] {
                    let later = written.replacingOccurrences(of: "\"\(reversal.rawValue)\"", with: unknown)
                    #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(later.utf8)) == plain)
                }
            }
        }
        let older = """
            {"actor":"user","operation":{"itemID":"a","type":"lock"},"schemaVersion":1,\
            "timestamp":"2026-09-21T14:13:20Z","variant":"main"}
            """
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(older.utf8)).reversal == nil)
    }

    @Test func aLineNewerThanTheNewestIsRefused() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living room", room: Samples.room)
        var line = HistoryEntry(
            timestamp: Self.date, variant: "main", operation: .setZonePurpose(zoneID: "media", purpose: .reading),
            actor: .user,
            request: EditRequestRecord(
                words: "Make this a reading corner", requested: .changeZoneIntent(zoneID: "media", purpose: .reading)))
        try store.append(line)
        #expect(try store.history() == [line])
        let newer = HistoryEntry.currentSchemaVersion + 1
        line.schemaVersion = newer
        try store.append(line)
        let refusal = ProjectStoreError.newerSchemaVersion(
            file: "history.jsonl line 2", found: newer, supported: HistoryEntry.currentSchemaVersion)
        #expect(throws: refusal) {
            try store.history()
        }
    }

    /// The newest version is the highest any line is written at, and a request never lowers a closet's answer's or an
    /// ignore's: a line that is both takes the higher.
    @Test func theNewestVersionReadsARequestAClosetsAnswerAndAnIgnore() throws {
        #expect(
            HistoryEntry.currentSchemaVersion
                == [
                    HistoryEntry.conversationSchemaVersion, HistoryEntry.closetSchemaVersion,
                    HistoryEntry.ignoredFindingsSchemaVersion, HistoryEntry.featureFinishesSchemaVersion,
                    HistoryEntry.designerFinishSchemaVersion, HistoryEntry.fixedFeatureEditsSchemaVersion,
                    HistoryEntry.closetFeaturesSchemaVersion, HistoryEntry.stackingSchemaVersion,
                    HistoryEntry.seatHeightSchemaVersion, HistoryEntry.coveringMakeSchemaVersion,
                    HistoryEntry.zebraSchemaVersion, HistoryEntry.aboutSchemaVersion,
                ].max())
        let request = EditRequestRecord(words: "Leave the chair", requested: .move(itemID: "chair", position: .zero))
        for operation in [
            EditOperation.ignoreFinding(Samples.ignoredSwing), .restoreFinding(Samples.ignoredSwing.identity),
        ] {
            let ignore = HistoryEntry(
                timestamp: Self.date, variant: "main", operation: operation, actor: .user, request: request)
            #expect(ignore.schemaVersion == HistoryEntry.ignoredFindingsSchemaVersion)
        }
        var line = HistoryEntry(
            timestamp: Self.date, variant: "main", roomAnswer: .removeCloset(closetID: "closet-1"), actor: .user)
        line.request = EditRequestRecord(words: "Remove it", requested: .remove(itemID: "dresser-2"))
        #expect(line.schemaVersion == 16)
        let decoded = try ContractCoding.decoder.decode(
            HistoryEntry.self, from: ContractCoding.encoder.encode(line))
        #expect(decoded == line && decoded.schemaVersion == 16)
    }

    @Test func requestWordsAreFoldedAndCapped() {
        #expect(EditRequestRecord.maximumWords == 500)
        let folded = EditRequestRecord(words: "a\n\n b", requested: .restyle(instruction: "warmer"))
        #expect(folded.words == "a b")
        let tabs = EditRequestRecord(words: "  move\tthe\r\nsofa  ", requested: .restyle(instruction: "warmer"))
        #expect(tabs.words == "move the sofa")
        let long = EditRequestRecord(words: String(repeating: "x", count: 600), requested: .restyle(instruction: ""))
        #expect(long.words.count == 500)
        #expect(long.words == String(repeating: "x", count: 500))
    }
}
