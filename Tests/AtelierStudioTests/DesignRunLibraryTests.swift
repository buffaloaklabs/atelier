import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `DesignRunLibrary`: each designer or critique run recorded under the house's `designer/` (decision 372).
struct DesignRunLibraryTests {
    private let date = ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z")!

    private func setUp() throws -> (directory: URL, library: DesignRunLibrary) {
        let directory = try temporaryDirectory()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        return (directory, DesignRunLibrary(house: house))
    }

    private func record(
        _ library: DesignRunLibrary, room: String = "living-rect", at date: Date, brief: String = "Movies."
    )
        throws -> DesignRunRecord
    {
        let made = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        return DesignRunRecord(
            id: library.newID(kind: .design, at: date), kind: .design, room: room,
            brief: DesignBrief(text: brief, roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
            model: "made-up:model", path: .intent,
            profileIDs: ["japandi", nil], startedAt: date, endedAt: date.addingTimeInterval(60),
            attempts: [
                .init(
                    attempt: 0, profileID: "japandi", ending: .saved,
                    call: DesignCallRecord(model: "made-up:model", startedAt: date, latencySeconds: 41),
                    made: made, variant: "japandi-20261205-1432"),
                .init(attempt: 1, profileID: nil, ending: .failed, failure: DesignFailure(kind: .answer, message: "x")),
            ])
    }

    @Test func aRecordRoundTrips() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = try record(library, at: date)
        try library.save(saved)
        #expect(saved.id == "20261205-223200-design")
        #expect(try library.record(saved.id) == saved)
        #expect(library.records(forRoom: "living-rect").records == [saved])
        #expect(library.records(forRoom: "bedroom-rect").records.isEmpty)
        #expect(library.newID(kind: .design, at: date) == "20261205-223200-design-2")
    }

    /// A record whose brief keeps a crib is written at version 2, which an older build refuses as newer; a record
    /// without a later kind stays version 1 (decisions 836 and 837).
    @Test func aRecordHoldingALaterKindIsVersionTwo() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plain = try record(library, at: date)
        #expect(plain.schemaVersion == 1)
        var crib = try record(library, at: date.addingTimeInterval(60))
        crib.brief.keptItems = [
            PlacedItem(
                id: "crib-1", kind: .crib, name: "Crib", size: ItemSize(width: 0.75, depth: 1.35, height: 0.9),
                position: Vec2(x: 1, z: 1), yawDegrees: 0, elevation: 0, mount: .floor, locked: true,
                placedBy: .user, zoneID: nil, rationale: nil)
        ]
        try library.save(crib)
        let saved = try library.record(crib.id)
        #expect(saved.schemaVersion == 2)
        #expect(DesignRunRecord.currentSchemaVersion == 2)
    }

    @Test func recordsComeNewestFirst() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let older = try record(library, at: date)
        try library.save(older)
        let newer = try record(library, at: date.addingTimeInterval(3600))
        try library.save(newer)
        #expect(library.records(forRoom: "living-rect").records.map(\.id) == [newer.id, older.id])
    }

    @Test func aNewerRecordIsRefused() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var saved = try record(library, at: date)
        saved.schemaVersion = 3
        try library.save(saved)
        #expect {
            _ = try library.record(saved.id)
        } throws: { error in
            (error as? DesignRunLibraryError)?.description.contains("newer") == true
        }
        let listed = library.records(forRoom: "living-rect")
        #expect(listed.records.isEmpty && listed.problems.count == 1)
    }

    @Test func aRecordBelowVersionOneIsUnreadable() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var saved = try record(library, at: date)
        saved.schemaVersion = 0
        try library.save(saved)
        #expect {
            _ = try library.record(saved.id)
        } throws: { error in
            (error as? DesignRunLibraryError)?.description.contains("at least 1") == true
        }
    }

    @Test func latestBriefReadsTheNewestDesignRecord() throws {
        let (directory, library) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(library.latestBrief(forRoom: "living-rect") == nil)
        try library.save(try record(library, at: date, brief: "First."))
        try library.save(try record(library, at: date.addingTimeInterval(60), brief: "Second."))
        try library.save(try record(library, room: "bedroom-rect", at: date.addingTimeInterval(120), brief: "Other."))
        #expect(library.latestBrief(forRoom: "living-rect")?.text == "Second.")
    }

    @Test func theFixtureHouseHasNoDesignerFolder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "fixture-house")
        let house = try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        let library = DesignRunLibrary(house: house)
        try library.save(try record(library, at: date))
        #expect(FileManager.default.fileExists(atPath: url.appending(path: "designer").path))
        try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        #expect(!FileManager.default.fileExists(atPath: url.appending(path: "designer").path))
    }
}
