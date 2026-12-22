import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A found closet attached to its room, as the room is added and to a room already in the house (decision 1322). Made-up
/// plans only.
struct ClosetAttachTests {
    typealias Export = SyntheticMagicPlanExport

    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// A house, its import library and a folder for what a test writes.
    private struct Setup {
        var directory: URL
        var house: House
        var library: ImportLibrary

        func remove() {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func setUp() throws -> Setup {
        let directory = try temporaryDirectory()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        return Setup(directory: directory, house: house, library: ImportLibrary(house: house))
    }

    private func create(_ export: Export, in setup: Setup, at date: Date? = nil) throws -> ImportRecord {
        let plan = setup.directory.appending(path: UUID().uuidString)
        try export.write(to: plan)
        return try setup.library.create(from: plan, at: date ?? self.date)
    }

    private func traps(in setup: Setup) throws -> ImportRecord {
        try create(
            .withTraps([
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ]), in: setup)
    }

    private func index(_ name: String, in record: ImportRecord) throws -> Int {
        try #require(record.rooms.firstIndex { $0.name == name })
    }

    @discardableResult
    private func addHall(
        _ record: ImportRecord, in setup: Setup, named name: String = "Made-up Hall", closets: [Int]? = nil
    ) throws -> HouseRoom {
        try setup.library.add(
            try index("Made-up Hall", in: record), of: record.id, name: name, ceilingHeight: 2.5, roomType: .other,
            closets: closets)
    }

    private static let eastDoors = [(uid: "east-1", u: 0.8 / 3), (uid: "east-2", u: 2.2 / 3)]

    /// A made-up floor whose uids stay the same from plan to plan: a hall 3 m deep, `west` meters longer to the west than
    /// 6 m, with `eastDoors` in its east wall and `others` elsewhere, and behind the east wall a 2 m × 3 m room.
    private func hallPlan(
        west: Double = 0, eastDoors: [(uid: String, u: Double)] = eastDoors,
        others: [(uid: String, wall: Int)] = [("front", 0)], neighbor: (type: String, label: String?) = ("Closet", nil),
        neighborCeiling: Double? = 2.4
    ) -> Export {
        func rectangle(_ width: Double) -> [Vec2] {
            [Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: 3), Vec2(x: 0, z: 3)]
        }
        func door(_ uid: String, wall: Int, u: Double) -> Export.ItemSpec {
            Export.ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: wall, u: u, width: 0.8, uid: uid)
        }
        let hall = Export.RoomSpec(
            type: "Hall", label: "Made-up Hall", origin: Vec2(x: -west, z: 0), points: rectangle(6 + west),
            ceilingHeight: 2.5,
            items: others.map { door($0.uid, wall: $0.wall, u: 0.3) }
                + eastDoors.map { door($0.uid, wall: 1, u: $0.u) },
            uid: "made-up-hall")
        let closet = Export.RoomSpec(
            type: neighbor.type, label: neighbor.label, origin: Vec2(x: 6.12, z: 0), points: rectangle(2),
            ceilingHeight: neighborCeiling, uid: "made-up-closet")
        return Export(floors: [.init(floorType: 0, ceilingHeight: 2.5, rooms: [hall, closet])])
    }

    private func isHallCloset(_ closet: Closet) -> Bool {
        let expected = [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)]
        return closet.outline.count == 4
            && expected.allSatisfy { corner in closet.outline.contains { $0.distance(to: corner) < 1e-6 } }
    }

    // MARK: Adding a room

    @Test func addingTheHallAttachesItsCloset() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let closetIndex = try index("Closet", in: record)
        #expect(record.schemaVersion == 1)
        #expect(record.rooms[closetIndex].isCloset == true)
        let added = try addHall(record, in: setup)
        let room = try setup.house.store(forRoom: added.slug).room()
        let closet = try #require(room.closets?.first)
        #expect(room.closets?.count == 1 && closet.id == "closet-1")
        #expect(isHallCloset(closet))
        #expect(closet.openingIDs.count == 2)
        #expect(closet.openingIDs.allSatisfy { room.opening($0)?.kind == .closetDoor })
        #expect(room.schemaVersion == 10)
        let stored = try setup.library.record(record.id)
        #expect(
            stored.rooms[closetIndex].attachments == [
                ClosetAttachment(slug: added.slug, closetID: "closet-1", ceilingUnconfirmed: false)
            ])
        #expect(stored.rooms[closetIndex].status == .pending)
        #expect(stored.schemaVersion == 3)
    }

    @Test func addingWithNoClosetsChosenIsAsBefore() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let added = try addHall(record, in: setup, closets: [])
        let room = try setup.house.store(forRoom: added.slug).room()
        #expect(room.closets == nil && room.schemaVersion < 10)
        #expect(!room.openings.contains { $0.kind == .closetDoor })
        let stored = try setup.library.record(record.id)
        #expect(stored.rooms.allSatisfy { $0.attachments == nil })
        #expect(stored.schemaVersion == 1)
    }

    @Test func aChosenProposalThatDoesNotExistIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        #expect(throws: ImportLibraryError.notAdjoining(9)) { try addHall(record, in: setup, closets: [9]) }
        #expect(try setup.house.rooms().isEmpty)
    }

    @Test func aProposalThatCannotBeAttachedIsLeftOutAndNamed() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var record = try create(hallPlan(), in: setup)
        // As a door taken out of the found room by hand would leave it.
        record.rooms[0].adjoining?[0].closet.openingIDs.append("door-9")
        try setup.library.save(record)
        let added = try addHall(record, in: setup)
        #expect(try setup.house.store(forRoom: added.slug).room().closets == nil)
        let stored = try setup.library.record(record.id)
        #expect(stored.rooms[1].attachments == nil)
        #expect(
            stored.rooms[0].log.entries.last?.message == "Closet was not attached: The room has no 'door-9'.")
    }

    @Test func aRecordWithoutAttachmentsKeepsItsVersion() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var record = try traps(in: setup)
        #expect(ImportRecord.schemaVersion(for: record.rooms) == 1)
        record.rooms[0].status = .updated(slug: "made-up")
        #expect(ImportRecord.schemaVersion(for: record.rooms) == 2)
        record.rooms[1].attachments = []
        #expect(ImportRecord.schemaVersion(for: record.rooms) == 2)
        record.rooms[1].attachments = [ClosetAttachment(slug: "a", closetID: "closet-1", ceilingUnconfirmed: false)]
        #expect(ImportRecord.schemaVersion(for: record.rooms) == 3)
    }

    @Test func aVersionFourRecordIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        try addHall(record, in: setup)
        try rewrite(record.id, in: setup) { $0["schemaVersion"] = 4 }
        #expect {
            try setup.library.record(record.id)
        } throws: { error in
            guard case ImportLibraryError.unreadable(let reason) = error else { return false }
            return reason.contains("newer than version 3")
        }
    }

    @Test func anOlderRecordStillReads() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        try rewrite(record.id, in: setup) { object in
            object["rooms"] = (object["rooms"] as? [[String: Any]])?.map {
                $0.filter { !["adjoining", "attachments", "isCloset"].contains($0.key) }
            }
        }
        let old = try setup.library.record(record.id)
        #expect(old.rooms.count == record.rooms.count)
        #expect(old.rooms.allSatisfy { $0.adjoining == nil && $0.isCloset == nil && $0.proposedClosets.isEmpty })
        let closet = try index("Closet", in: old)
        #expect(try setup.library.attachTargets(for: closet, of: old.id).isEmpty)
        let added = try addHall(old, in: setup)
        #expect(try setup.house.store(forRoom: added.slug).room().closets == nil)
    }

    /// Changes the record's JSON on disk.
    private func rewrite(_ id: String, in setup: Setup, _ change: (inout [String: Any]) -> Void) throws {
        let file = setup.library.url.appending(path: "\(id)/import.json")
        var object = try #require(
            try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        change(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: file)
    }

    @Test func addWarnsWhenNoWayInIsLeft() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let trapsRecord = try traps(in: setup)
        let trapsHall = try index("Made-up Hall", in: trapsRecord)
        #expect(try !setup.library.leavesNoWayIn(trapsHall, of: trapsRecord.id, closets: nil))
        let record = try create(hallPlan(others: []), in: setup)
        #expect(try setup.library.leavesNoWayIn(0, of: record.id, closets: nil))
        #expect(try setup.library.leavesNoWayIn(0, of: record.id, closets: [0]))
        #expect(try !setup.library.leavesNoWayIn(0, of: record.id, closets: []))
        // The closet itself has no doors but the hall's, and takes none away.
        #expect(try !setup.library.leavesNoWayIn(1, of: record.id, closets: nil))
        let added = try addHall(record, in: setup)
        let room = try setup.house.store(forRoom: added.slug).room()
        #expect(room.closets?.count == 1)
        #expect(room.annotationGaps.contains(.noDoorOrPassage))
    }

    // MARK: Attach to…

    @Test func attachTargetsListsThePendingAndTheHouseParent() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let (hall, closet) = (try index("Made-up Hall", in: record), try index("Closet", in: record))
        let pending = try setup.library.attachTargets(for: closet, of: record.id)
        #expect(pending.map(\.parentIndex) == [hall])
        #expect(pending.map(\.parentName) == ["Made-up Hall"])
        #expect(pending.map(\.slug) == [nil])
        #expect(pending.first?.proposal.foundIndex == closet)
        try addHall(record, in: setup, named: "Front Hall", closets: [])
        let added = try setup.library.attachTargets(for: closet, of: record.id)
        #expect(added.map(\.parentName) == ["Front Hall"])
        #expect(added.map(\.slug) == ["front-hall"])
    }

    @Test func attachingToTheHouseRoomAnswersOnce() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let closetIndex = try index("Closet", in: record)
        let hall = try addHall(record, in: setup, closets: [])
        let attachment = try setup.library.attach(closetIndex, of: record.id, toRoom: hall.slug, at: date)
        #expect(attachment == ClosetAttachment(slug: hall.slug, closetID: "closet-1", ceilingUnconfirmed: false))
        let store = try setup.house.store(forRoom: hall.slug)
        let room = try store.room()
        #expect(room.closets?.count == 1 && room.schemaVersion == 10)
        #expect(room.closets?.first.map(isHallCloset) == true)
        let history = try store.history()
        #expect(history.count == 1)
        let line = try #require(history.first)
        #expect(line.schemaVersion == HistoryEntry.closetSchemaVersion && line.actor == .user)
        #expect(try line.variant == store.manifest().activeVariant)
        #expect(line.timestamp == date)
        guard case .addCloset = line.roomAnswer else {
            Issue.record("The line is not an addCloset answer.")
            return
        }
        let stored = try setup.library.record(record.id)
        #expect(stored.rooms[closetIndex].attachments == [attachment])
        #expect(stored.rooms[closetIndex].status == .pending)
    }

    /// The hall was added from an earlier plan. The newer one makes it 0.5 m longer to the west, which moves its origin,
    /// and adds a door before the closet's, which renumbers them.
    @Test func attachingAfterReimportMapsTheDoorsByUID() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(hallPlan(), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        let second = try create(
            hallPlan(west: 0.5, others: [("front", 0), ("back", 2)]), in: setup, at: date.addingTimeInterval(60))
        let target = try #require(try setup.library.attachTargets(for: 1, of: second.id).first)
        #expect(target.slug == hall.slug)
        try setup.library.attach(1, of: second.id, toRoom: hall.slug, at: date)
        let room = try setup.house.store(forRoom: hall.slug).room()
        let closet = try #require(room.closets?.first)
        #expect(closet.openingIDs.compactMap { room.opening($0)?.sourceUID }.sorted() == ["east-1", "east-2"])
        #expect(Set(closet.openingIDs) != Set(target.proposal.closet.openingIDs))
        #expect(isHallCloset(closet))
        #expect(try setup.library.record(second.id).rooms[1].attachments?.map(\.slug) == [hall.slug])
        #expect(try setup.library.record(first.id).rooms[1].attachments == nil)
    }

    @Test func attachingWhenTheDoorIsGoneIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(hallPlan(eastDoors: [Self.eastDoors[0]]), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        let before = try setup.house.store(forRoom: hall.slug).room()
        let second = try create(hallPlan(), in: setup, at: date.addingTimeInterval(60))
        let missing = try #require(second.rooms[0].room.openings.first { $0.sourceUID == "east-2" }).id
        let error = ImportLibraryError.closetDoorNotInHouseRoom(missing, room: "Made-up Hall")
        #expect(throws: error) { try setup.library.attach(1, of: second.id, toRoom: hall.slug, at: date) }
        #expect(
            error.description
                == "\(missing) is not in Made-up Hall as it is in the house. Update the room from this plan first.")
        #expect(try setup.house.store(forRoom: hall.slug).room() == before)
        #expect(try setup.library.record(second.id).rooms[1].attachments == nil)
    }

    @Test func attachingTheSameSourceTwiceIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let closetIndex = try index("Closet", in: record)
        let hall = try addHall(record, in: setup)
        #expect {
            try setup.library.attach(closetIndex, of: record.id, toRoom: hall.slug, at: date)
        } throws: { error in
            guard case ImportLibraryError.answer(.closetAlreadyAttached(_, "closet-1")) = error else { return false }
            return true
        }
        #expect(try setup.house.store(forRoom: hall.slug).room().closets?.count == 1)
        #expect(try setup.library.record(record.id).rooms[closetIndex].attachments?.count == 1)
    }

    @Test func anUnrecognizedNeighborCanBeAttached() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(hallPlan(neighbor: ("Other", "Made-up Nook")), in: setup)
        #expect(record.rooms[1].isCloset == false)
        #expect(record.rooms[0].proposedClosets.isEmpty)
        let hall = try addHall(record, in: setup)
        #expect(try setup.house.store(forRoom: hall.slug).room().closets == nil)
        try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date)
        #expect(try setup.house.store(forRoom: hall.slug).room().closets?.map(\.name) == ["Made-up Nook"])
    }

    @Test func aRoomThatAdjoinsNothingIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let laundry = try index("Made-up Laundry", in: record)
        let hall = try addHall(record, in: setup)
        #expect(try setup.library.attachTargets(for: laundry, of: record.id).isEmpty)
        #expect(throws: ImportLibraryError.notAdjoining(laundry)) {
            try setup.library.attach(laundry, of: record.id, toRoom: hall.slug, at: date)
        }
        #expect(
            ImportLibraryError.notAdjoining(laundry).description
                == "That room does not adjoin a room through a door.")
    }

    // MARK: After attaching

    @Test func theClosetCeilingIsToMeasureUntilConfirmed() throws {
        let setup = try setUp()
        defer { setup.remove() }
        // The hall comes from one record and its closet from a later one.
        let first = try create(hallPlan(), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        #expect(
            setup.library.pending(forRoom: hall.slug).unconfirmed.contains(.closetCeiling(closetID: "closet-1"))
                == false)
        let second = try create(hallPlan(neighborCeiling: nil), in: setup, at: date.addingTimeInterval(60))
        let attachment = try setup.library.attach(1, of: second.id, toRoom: hall.slug, at: date)
        #expect(attachment.ceilingUnconfirmed)
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        #expect(setup.library.pending(forRoom: hall.slug).unconfirmed.contains(value))
        #expect(setup.library.pending(forRoom: hall.slug, in: first.id).unconfirmed.contains(value))
        try setup.library.confirm(value, forRoom: hall.slug, in: first.id)
        #expect(!setup.library.pending(forRoom: hall.slug).unconfirmed.contains(value))
        #expect(
            try setup.library.record(second.id).rooms[1].attachments == [
                ClosetAttachment(slug: hall.slug, closetID: "closet-1", ceilingUnconfirmed: false)
            ])
    }

    @Test func aNewCeilingOrARemovedClosetSettlesTheCeiling() throws {
        let room = try ClosetSamples.hallWithCloset()
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        var closet = try #require(room.closets?.first)
        closet.name = "Linen closet"
        #expect(!ImportLibrary.answer(.setCloset(closet), settles: value, in: room))
        closet.ceilingHeight = 2.3
        #expect(ImportLibrary.answer(.setCloset(closet), settles: value, in: room))
        #expect(!ImportLibrary.answer(.setCloset(closet), settles: .closetCeiling(closetID: "closet-2"), in: room))
        #expect(ImportLibrary.answer(.removeCloset(closetID: "closet-1"), settles: value, in: room))
        #expect(!ImportLibrary.answer(.ceilingHeight(2.3), settles: value, in: room))
    }

    @Test func deletingTheRoomDropsItsAttachments() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let hall = try addHall(record, in: setup)
        #expect(try setup.library.release(hall.slug) == 1)
        let stored = try setup.library.record(record.id)
        #expect(stored.rooms.allSatisfy { $0.attachments == nil && $0.status == .pending })
        #expect(stored.schemaVersion == 1)
    }
}
