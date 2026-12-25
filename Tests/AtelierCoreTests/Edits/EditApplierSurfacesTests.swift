import Foundation
import Testing

@testable import AtelierCore

/// `setSurfaces`: a layout's proposed finishes set and cleared through the validator, and the history lines of
/// finishes at version 5 (decision 763).
struct EditApplierSurfacesTests {
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let oak = SurfaceFinish(kind: .wood, source: .lab)

    private func livingRectGood() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    @Test func setSurfacesSetsAndClearsTheProposal() throws {
        let (room, layout) = try livingRectGood()
        let proposal = RoomSurfaces(floor: Self.oak, wallFinishes: [WallFinish(wallID: "wall-2", finish: Self.green)])
        let set = EditApplier.apply([.setSurfaces(proposal)], to: layout, in: room)
        #expect(set.applied == [0] && set.refused.isEmpty)
        let edited = try #require(set.layout)
        #expect(edited.proposedSurfaces == proposal)
        #expect(edited.schemaVersion == 2)
        #expect(edited.items == layout.items)
        for clear in [RoomSurfaces?.none, RoomSurfaces()] {
            let cleared = try #require(EditApplier.apply([.setSurfaces(clear)], to: edited, in: room).layout)
            #expect(cleared.proposedSurfaces == nil)
            #expect(cleared.schemaVersion == 1)
            let data = try ContractCoding.encoder.encode(cleared)
            #expect(!String(decoding: data, as: UTF8.self).contains("proposedSurfaces"))
        }
    }

    @Test func theLastSetSurfacesInABatchWins() throws {
        let (room, layout) = try livingRectGood()
        let result = EditApplier.apply(
            [.setSurfaces(RoomSurfaces(floor: Self.oak)), .setSurfaces(RoomSurfaces(walls: Self.green))], to: layout,
            in: room)
        #expect(result.applied == [0, 1])
        #expect(result.layout?.proposedSurfaces == RoomSurfaces(walls: Self.green))
    }

    @Test func setSurfacesNamingAnUnknownWallIsAnIssue() throws {
        let (room, layout) = try livingRectGood()
        let result = EditApplier.apply(
            [.setSurfaces(RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: Self.green)]))], to: layout,
            in: room)
        #expect(result.layout == nil)
        #expect(result.issues.map(\.path) == ["/proposedSurfaces/wallFinishes/0/wallID"])
    }

    @Test func setSurfacesRoundTripsAndMatchesItsSchema() throws {
        for operation in [EditOperation.setSurfaces(RoomSurfaces(floor: Self.oak)), .setSurfaces(nil)] {
            let data = try ContractCoding.encoder.encode(operation)
            #expect(try ContractCoding.decoder.decode(EditOperation.self, from: data) == operation)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: EditOperation.jsonSchema, definitions: ContractSchemas.definitions
                ).isEmpty)
        }
    }

    @Test func historyLinesForSurfacesAreVersionFive() throws {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.roomSurfacesSchemaVersion <= HistoryEntry.currentSchemaVersion)
        let answer = HistoryEntry(
            timestamp: date, variant: "main", roomAnswer: .surfaces(RoomSurfaces(floor: Self.oak)), actor: .user)
        #expect(answer.schemaVersion == 5)
        let edit = HistoryEntry(timestamp: date, variant: "main", operation: .setSurfaces(nil), actor: .user)
        #expect(edit.schemaVersion == 5)
        #expect(
            HistoryEntry(timestamp: date, variant: "main", roomAnswer: .ceilingHeight(2.5), actor: .user)
                .schemaVersion == 4)
        #expect(
            HistoryEntry(
                timestamp: date, variant: "main", operation: .move(itemID: "a", position: Vec2(x: 1, z: 1)),
                actor: .user
            )
            .schemaVersion == 1)
        for line in [answer, edit] {
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                )
                .isEmpty)
        }
    }

    @Test func aVersionSevenLineIsRefusedAsNewer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living room", room: Samples.room)
        var line = HistoryEntry(
            timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", operation: .setSurfaces(nil),
            actor: .user)
        try store.append(line)
        #expect(try store.history() == [line])
        let current = HistoryEntry.currentSchemaVersion
        line.schemaVersion = current + 1
        try store.append(line)
        #expect(
            throws: ProjectStoreError.newerSchemaVersion(
                file: "history.jsonl line 2", found: current + 1, supported: current)
        ) {
            try store.history()
        }
    }
}
