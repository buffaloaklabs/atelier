import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `Opening.sourceUID` from the MagicPlan importer, and the one-time match of an older room's openings to a stored
/// plan's (decisions 895 and 896). Made-up plans only.
struct SourceUIDMatchTests {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func fixture(_ name: String) throws -> Room {
        try fixtureCatalog.room(name).validated()
    }

    @Test func theImporterRecordsTheFloorLevelInstancesUID() throws {
        let export = SyntheticMagicPlanExport.row(of: [try fixture("living-rect")])
        let data = Data(export.planXML().utf8)
        let plan = try MagicPlanPlanFile(data: data)
        let floorUIDs = Set(plan.floors[0].instances.values.compactMap(\.uid))
        let found = try MagicPlanImporter(capturedAt: date).importPlan(planXML: data).rooms[0].extracted.room
        #expect(!found.openings.isEmpty)
        #expect(found.openings.allSatisfy { $0.sourceUID != nil && floorUIDs.contains($0.sourceUID!) })
        #expect(Set(found.openings.compactMap(\.sourceUID)).count == found.openings.count)
        // The room's own uid makes it version 8 (decision 1040).
        #expect(found.schemaVersion == 8)
    }

    @Test func aCaptureCarriesNoSourceUIDAndStaysAtItsVersion() throws {
        let room = try fixture("living-rect")
        #expect(room.openings.allSatisfy { $0.sourceUID == nil })
        #expect(room.schemaVersion < 6)
    }

    @Test func anOlderRoomIsMatchedByPosition() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let plan = directory.appending(path: "export")
        try SyntheticMagicPlanExport.row(of: [try fixture("living-rect")]).write(to: plan)
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let added = try library.add(0, of: record.id, name: "Example Living", ceilingHeight: 2.5, roomType: .livingRoom)
        let withUIDs = try house.store(forRoom: added.slug).room()
        var older = withUIDs
        for index in older.openings.indices { older.openings[index].sourceUID = nil }
        // A room added before rooms carried their uid (decision 1040).
        older.sourceUID = nil
        older.schemaVersion = older.lowestSchemaVersion

        let proposal = SourceUIDMatcher.proposal(for: older, slug: added.slug, library: library)
        #expect(proposal.importID == record.id)
        #expect(proposal.unmatched.isEmpty)
        #expect(proposal.pairs.count == older.openings.count)
        #expect(proposal.pairs.allSatisfy { $0.distance < 1e-6 })
        let answered = try older.answering(try #require(proposal.answer))
        #expect(answered.openings.map(\.sourceUID) == withUIDs.openings.map(\.sourceUID))
        #expect(answered.schemaVersion == 6)
    }

    @Test func anOpeningMovedFarFromThePlansIsLeftUnmatched() throws {
        let reference = try MagicPlanImporter(capturedAt: date)
            .importPlan(planXML: Data(SyntheticMagicPlanExport.row(of: [try fixture("living-rect")]).planXML().utf8))
            .rooms[0].extracted.room
        var older = reference
        for index in older.openings.indices { older.openings[index].sourceUID = nil }
        let moved = try #require(older.openings.firstIndex { $0.kind == .window })
        older.openings[moved].offset += 0.4
        let proposal = SourceUIDMatcher.match(room: older, reference: reference)
        #expect(proposal.unmatched == [older.openings[moved].id])
        #expect(proposal.pairs.count == older.openings.count - 1)
    }

    @Test func twoOpeningsOfOnePlaceAreNeverGuessed() throws {
        let reference = try MagicPlanImporter(capturedAt: date)
            .importPlan(planXML: Data(SyntheticMagicPlanExport.row(of: [try fixture("living-rect")]).planXML().utf8))
            .rooms[0].extracted.room
        var older = reference
        for index in older.openings.indices { older.openings[index].sourceUID = nil }
        var crowded = reference
        let window = try #require(crowded.openings.first { $0.kind == .window })
        var twin = window
        twin.id = "window-twin"
        twin.sourceUID = "made-up-twin-uid"
        crowded.openings.append(twin)
        let proposal = SourceUIDMatcher.match(room: older, reference: crowded)
        #expect(proposal.unmatched.contains(window.id))
        #expect(!proposal.pairs.contains { $0.openingID == window.id })
    }

    @Test func aRoomWithoutAStoredPlanHasNothingToMatch() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let proposal = SourceUIDMatcher.proposal(
            for: try fixture("living-rect"), slug: "living-rect", library: ImportLibrary(house: house))
        #expect(proposal.pairs.isEmpty && proposal.unavailable != nil)
    }

    @Test func theAnswerRoundTripsAndRefusesBadIDs() throws {
        let answer = RoomAnswer.sourceUIDs([OpeningSourceUID(openingID: "window-1", sourceUID: "made-up-1")])
        let data = try ContractCoding.encoder.encode(answer)
        #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
        let room = try fixture("living-rect")
        #expect(throws: RoomAnswerError.self) {
            try room.answering(.sourceUIDs([OpeningSourceUID(openingID: "nope", sourceUID: "x")]))
        }
        #expect(throws: RoomAnswerError.self) {
            try room.answering(.sourceUIDs([OpeningSourceUID(openingID: "window-1", sourceUID: " ")]))
        }
        #expect(HistoryEntry.schemaVersion(for: answer) == HistoryEntry.coveringsSchemaVersion)
    }
}
