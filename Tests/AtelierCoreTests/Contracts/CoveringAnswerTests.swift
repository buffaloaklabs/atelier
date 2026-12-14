import Foundation
import Testing

@testable import AtelierCore

/// Coverings change by an answer on the room and a `setCoverings` edit on a layout, each written at history version
/// 10, and a door's glass by its own answer (decision 883).
struct CoveringAnswerTests {
    static let honeycomb = WindowCovering(type: .honeycomb, mount: .inside, source: .lab)
    static let roller = WindowCovering(type: .roller, mount: .onDoor, opacity: .blackout, source: .hex)

    @Test func theCoveringsAnswerSetsAndClears() throws {
        let set = try Samples.room.answering(
            .coverings([OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]))
        #expect(set.coverings?.count == 1)
        #expect(set.schemaVersion == 6)
        let cleared = try set.answering(.coverings([]))
        #expect(cleared.coverings == nil)
        #expect(cleared.schemaVersion == 1)
        #expect(try set.answering(.coverings(nil)) == cleared)
    }

    @Test func aCoveringOnADoorWithoutGlassIsRefused() throws {
        #expect(throws: RoomAnswerError.self) {
            try Samples.room.answering(.coverings([OpeningCovering(openingID: "door-1", covering: Self.roller)]))
        }
        let glazed = try Samples.room.answering(.glazed(openingID: "door-1", glazed: true))
        #expect(glazed.opening("door-1")?.glazed == true)
        #expect(glazed.schemaVersion == 6)
        let covered = try glazed.answering(.coverings([OpeningCovering(openingID: "door-1", covering: Self.roller)]))
        #expect(covered.coverings?.first?.openingID == "door-1")
    }

    @Test func glassCannotBeTakenFromACoveredDoor() throws {
        let covered = try Samples.room.answering(.glazed(openingID: "door-1", glazed: true))
            .answering(.coverings([OpeningCovering(openingID: "door-1", covering: Self.roller)]))
        #expect(throws: RoomAnswerError.coveredOpening(openingID: "door-1")) {
            try covered.answering(.glazed(openingID: "door-1", glazed: false))
        }
        #expect(throws: RoomAnswerError.coveredOpening(openingID: "door-1")) {
            try covered.answering(.door(openingID: "door-1", kind: .passage, swing: nil))
        }
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            try covered.answering(.glazed(openingID: "window-1", glazed: true))
        }
        #expect(throws: RoomAnswerError.wrongKind(id: "passage-1", kind: "passage")) {
            try covered.answering(.glazed(openingID: "passage-1", glazed: true))
        }
        // An uncovered glazed door made a passage loses its glass, which a passage cannot have.
        let glazed = try Samples.room.answering(.glazed(openingID: "door-1", glazed: true))
        let passage = try glazed.answering(.door(openingID: "door-1", kind: .passage, swing: nil))
        #expect(passage.opening("door-1")?.glazed == nil)
        #expect(passage.schemaVersion == 1)
    }

    @Test func answersAndTheEditAreWrittenAtVersionTen() throws {
        #expect(HistoryEntry.coveringsSchemaVersion == 10)
        let answers: [RoomAnswer] = [
            .coverings([OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]), .coverings(nil),
            .glazed(openingID: "door-1", glazed: true),
        ]
        for answer in answers {
            let line = HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user)
            #expect(line.schemaVersion == 10)
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data).change == line.change)
        }
        for operation: EditOperation in [
            .setCoverings([OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]), .setCoverings(nil),
        ] {
            let line = HistoryEntry(timestamp: Date(), variant: "main", operation: operation, actor: .user)
            #expect(line.schemaVersion == 10)
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data).change == line.change)
        }
        #expect(HistoryEntry.schemaVersion(for: .surfaces(nil)) == 5)
        #expect(HistoryEntry.schemaVersion(for: .setSurfaces(nil)) == 5)
    }

    @Test func setCoveringsIsAppliedAndValidatedAndTheLastWins() throws {
        let room = try PreparedRoom(Samples.room)
        let first = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        let last = [OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .woodBlind, source: .lab))]
        let result = EditApplier.apply([.setCoverings(first), .setCoverings(last)], to: Samples.layout, in: room)
        let layout = try #require(result.layout)
        #expect(layout.proposedCoverings == last)
        #expect(layout.schemaVersion == 5)
        let cleared = try #require(EditApplier.apply([.setCoverings([])], to: layout, in: room).layout)
        #expect(cleared.proposedCoverings == nil)
        #expect(cleared.schemaVersion == 1)
        let refused = EditApplier.apply(
            [.setCoverings([OpeningCovering(openingID: "door-1", covering: Self.roller)])], to: Samples.layout,
            in: room)
        #expect(!refused.issues.isEmpty)
    }
}
