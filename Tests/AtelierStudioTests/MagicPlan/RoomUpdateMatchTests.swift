import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Matching a newer plan's found rooms to the house's rooms (decision 1041).
struct RoomUpdateMatchTests {
    private func matches(_ fixture: UpdateTestHouse) -> [RoomUpdateMatch] {
        let records = fixture.library.records().records
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records)
        return RoomUpdateMatcher.matches(record: fixture.afterRecord, rooms: rooms, records: records)
    }

    /// Clears the house room's `sourceUID`, as for a room added before rooms carried one.
    private func forgetUID(_ fixture: UpdateTestHouse, setting uid: String? = nil) throws {
        let store = try fixture.store
        let room = try store.room()
        var older = room
        older.sourceUID = uid
        older.schemaVersion = older.lowestSchemaVersion
        let data = try ContractCoding.encoder.encode(older)
        try data.write(to: store.url.appending(path: "room.json"))
    }

    @Test func aRoomIsMatchedByItsUID() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        #expect(matches(fixture) == [RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID)])
    }

    @Test func anOlderRoomIsMatchedByItsImportRecord() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try forgetUID(fixture)
        #expect(matches(fixture) == [RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .importRecord)])
    }

    @Test func aRoomMagicPlanNamesByAnotherUIDIsNotMatchedByRecord() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try forgetUID(fixture, setting: "another-room")
        #expect(matches(fixture).isEmpty)
    }

    @Test func twoFoundRoomsOfOneFloorAndNameMatchNeitherByRecord() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try forgetUID(fixture)
        var record = fixture.afterRecord
        record.rooms.append(record.rooms[0])
        #expect(
            RoomUpdateMatcher.matches(
                record: record,
                rooms: RoomUpdateMatcher.updatableRooms(house: fixture.house, records: [fixture.beforeRecord]),
                records: [fixture.beforeRecord, record]
            ).isEmpty)
    }

    @Test func aRoomThatLeftTheHouseIsNotMatched() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try forgetUID(fixture)
        let records = fixture.library.records().records
        #expect(RoomUpdateMatcher.matches(record: fixture.afterRecord, rooms: [], records: records).isEmpty)
    }

    @Test func aRoomThatDidNotComeFromMagicPlanIsNeverOffered() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try fixture.house.addRoom(try fixtureCatalog.room("bedroom-rect").validated(), name: "Made-up Bedroom")
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: fixture.library.records().records)
        #expect(rooms.map(\.slug) == [fixture.slug])
        #expect(rooms[0].floor == "Made-up Floor" && rooms[0].foundName == "Made-up Living")
    }

    @Test func anAddedFoundRoomIsNotMatchedAgain() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        var record = fixture.afterRecord
        record.rooms[0].status = .updated(slug: fixture.slug)
        let records = fixture.library.records().records
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records)
        #expect(RoomUpdateMatcher.matches(record: record, rooms: rooms, records: records).isEmpty)
    }

    @Test func candidatesAreTheFloorsMagicPlanRooms() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: fixture.library.records().records)
        var found = fixture.afterRecord.rooms[0]
        #expect(RoomUpdateMatcher.candidates(for: found, rooms: rooms).map(\.slug) == [fixture.slug])
        found.floor = "Made-up Upstairs"
        #expect(RoomUpdateMatcher.candidates(for: found, rooms: rooms).map(\.slug) == [fixture.slug])
        var other = rooms[0]
        other.slug = "made-up-other"
        other.floor = "Made-up Upstairs"
        #expect(RoomUpdateMatcher.candidates(for: found, rooms: rooms + [other]).map(\.slug) == ["made-up-other"])
    }

    @Test func openingsAgreementCountsSharedUIDs() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let agreement = RoomUpdateMatcher.openingAgreement(
            old: try fixture.store.room(), new: fixture.afterRecord.rooms[0].room)
        #expect(agreement.agree == 2 && agreement.total == 3)
    }

    @Test func anUpdatedRecordIsVersionTwoAndAVersionOneRecordStillReads() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        #expect(fixture.afterRecord.schemaVersion == 1)
        var record = fixture.afterRecord
        record.rooms[0].status = .updated(slug: fixture.slug)
        try fixture.library.save(record)
        let read = try fixture.library.record(record.id)
        #expect(read.schemaVersion == 2 && read.rooms[0].status == .updated(slug: fixture.slug))
        #expect(try fixture.library.record(fixture.beforeRecord.id).schemaVersion == 1)
        #expect(fixture.library.recordAdding(fixture.slug) == record.id)
        #expect(read.rooms[0].isAdded && !read.rooms[0].canAdd)
    }

    // MARK: The review's fixes (decision 1055)

    @Test func twoFoundRoomsWithOneUIDMatchNeither() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        var record = fixture.afterRecord
        var twin = record.rooms[0]
        twin.name = "Made-up Twin"
        record.rooms.append(twin)
        let records = fixture.library.records().records
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records)
        #expect(
            !RoomUpdateMatcher.matches(record: record, rooms: rooms, records: records).contains { $0.how == .sourceUID }
        )
    }

    @Test func ruleTwoReadsTheNewestImportOfTheHouseRoom() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        try forgetUID(fixture)
        let records = fixture.library.records().records
        var rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records)
        // The house room's newest import called it something else: a renamed room in MagicPlan matches nothing by name.
        rooms[0].foundName = "Made-up Office"
        #expect(RoomUpdateMatcher.matches(record: fixture.afterRecord, rooms: rooms, records: records).isEmpty)
    }

    // MARK: Closets (decision 1324)

    @Test func aFoundClosetAlreadyAttachedIsNotANewRoom() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        let records = fixture.library.records().records
        let rooms = RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records)
        let record = fixture.afterRecord
        #expect(record.rooms.map(\.name) == ["Made-up Hall", "Closet"])
        #expect(
            RoomUpdateMatcher.attachedClosets(record: record, rooms: rooms) == [1: "Closet of Made-up Hall"])
        #expect(
            RoomUpdateMatcher.matches(record: record, rooms: rooms, records: records) == [
                RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID)
            ])
        // Without the closet in the house room, the found closet is offered as any other room is.
        var plain = rooms
        plain[0].room.closets = nil
        #expect(RoomUpdateMatcher.attachedClosets(record: record, rooms: plain).isEmpty)
    }
}
