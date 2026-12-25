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
        var record = try create(ClosetSamples.hallPlan(), in: setup)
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

    // MARK: A closet lower than its door (decision 1430)

    /// An import from before the check may still propose a low closet: adding its room leaves it out in words, and
    /// attaching it refuses.
    @Test func aProposalLowerThanItsDoorIsRefusedInWords() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var record = try create(ClosetSamples.hallPlan(), in: setup)
        record.rooms[0].adjoining?[0].closet.ceilingHeight = 1.9
        try setup.library.save(record)
        let (added, notAttached, _) = try setup.library.addReporting(
            0, of: record.id, name: "Upper Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        let store = try setup.house.store(forRoom: added.slug)
        #expect(try store.room().closets == nil)
        // The log keeps meters; what a person reads has none.
        let said = try #require(notAttached.first)
        #expect(said.hasPrefix("Closet was not attached: The ceiling has to be at least as high as the top of "))
        #expect(said.hasSuffix("(6′ 8½″). If the door's height is wrong, correct that instead."))
        let note = try setup.library.record(record.id).rooms[0].log.entries.last?.message
        #expect(note?.hasPrefix("Closet was not attached: ") == true)
        let words = "is 1.90 m, below the top of opening"
        #expect(note?.contains(words) == true)
        #expect {
            try setup.library.attach(1, of: record.id, toRoom: added.slug, at: date)
        } throws: { error in
            (error as? ImportLibraryError)?.description.hasSuffix(
                "(6′ 8½″). If the door's height is wrong, correct that instead.") == true
        }
        #expect(try store.room().closets == nil && store.history().isEmpty)
    }

    /// A house room too low for its neighbor's door is still listed, so attaching it says why it cannot be a closet
    /// there; one stored so already can still have its attachment recorded.
    @Test func aHouseRoomLowerThanTheDoorIsListedAndRefusedInWords() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.hallPlan(), in: setup)
        let hall = try addHall(record, in: setup, closets: [])
        let closet = try addCloset(record, in: setup)
        // The owner measured the hall's side of the door taller than the closet, 2.4 m.
        let store = try setup.house.store(forRoom: hall.slug)
        let doorID = try #require(record.rooms[0].adjoining?.first?.closet.openingIDs.first)
        let measured = RoomAnswer.measurement(openingID: doorID, sillHeight: nil, height: 2.45)
        let before = try store.room()
        try store.replaceRoom(
            with: try before.answering(measured), expecting: before,
            recording: HistoryEntry(timestamp: date, variant: "main", roomAnswer: measured, actor: .user))
        let candidate = try #require(candidates(closet, in: setup).first)
        #expect(candidate.parentSlug == hall.slug && candidate.closet.ceilingHeight == 2.4)
        func attach() throws(ImportLibraryError) -> HouseClosetAttach.Outcome {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: false, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        #expect {
            try attach()
        } throws: { error in
            (error as? ImportLibraryError)?.description
                == "The closet was not attached: The ceiling has to be at least as high as the top of \(doorID) "
                + "(8′ ½″). If the door's height is wrong, correct that instead."
        }
        let bare = try store.room()
        #expect(bare.closets == nil)

        // As a build from before the check attached it, its record never saved.
        let answer = RoomAnswer.addCloset(candidate.closet, door: nil)
        try store.replaceRoom(
            with: try bare.applying(answer).validated(), expecting: bare,
            recording: HistoryEntry(timestamp: date, variant: "main", roomAnswer: answer, actor: .user))
        #expect(candidates(closet, in: setup).map(\.parentSlug) == [hall.slug])
        #expect(try attach() == .init(closetID: "closet-1", removed: false, warnings: []))
        #expect(try setup.library.record(record.id).rooms[1].attachments?.map(\.closetID) == ["closet-1"])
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
        let record = try create(ClosetSamples.hallPlan(others: []), in: setup)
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

    // MARK: Attach as a Closet to…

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
        // The same from what is already read, by the record's status and by a match.
        var stored = try setup.library.record(record.id)
        let names = ["front-hall": "Front Hall"]
        #expect(
            ImportLibrary.attachTargets(for: closet, in: stored, roomNames: names, matches: []) == added)
        stored.rooms[hall].status = .pending
        #expect(ImportLibrary.attachTargets(for: closet, in: stored, roomNames: names, matches: []) == pending)
        let match = RoomUpdateMatch(foundIndex: hall, slug: "front-hall", how: .sourceUID)
        #expect(ImportLibrary.attachTargets(for: closet, in: stored, roomNames: names, matches: [match]) == added)
        // A room the house no longer lists is no parent.
        #expect(ImportLibrary.attachTargets(for: closet, in: stored, roomNames: [:], matches: [match]) == pending)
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

    /// A layout of the house room still ignores a finding of a closet since removed, whose ID the new one must not take
    /// (decision 1432).
    @Test func attachingAfterARemovalSkipsTheIgnoredClosetsID() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try traps(in: setup)
        let closetIndex = try index("Closet", in: record)
        let hall = try addHall(record, in: setup, closets: [])
        let store = try setup.house.store(forRoom: hall.slug)
        let variant = try store.manifest().activeVariant
        var layout = try store.layout(variant: variant)
        let ignore = IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "doorApproachClear", key: "", itemIDs: [], openingIDs: ["door-6"], featureIDs: [],
                closetID: "closet-1"),
            ignoredAt: date)
        layout.ignoredFindings = [ignore]
        try store.save(layout: layout, variant: variant)
        let attachment = try setup.library.attach(closetIndex, of: record.id, toRoom: hall.slug, at: date)
        #expect(attachment.closetID == "closet-2")
        #expect(try store.room().closets?.map(\.id) == ["closet-2"])
        #expect(try setup.library.record(record.id).rooms[closetIndex].attachments == [attachment])
        #expect(try store.layout(variant: variant).ignoredFindings == [ignore])
    }

    /// The hall was added from an earlier plan. The newer one makes it 0.5 m longer to the west, which moves its origin,
    /// and adds a door before the closet's, which renumbers them.
    @Test func attachingAfterReimportMapsTheDoorsByUID() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(ClosetSamples.hallPlan(), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        let second = try create(
            ClosetSamples.hallPlan(west: 0.5, others: [("front", 0), ("back", 2)]), in: setup,
            at: date.addingTimeInterval(60))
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
        let first = try create(ClosetSamples.hallPlan(eastDoors: [ClosetSamples.eastDoors[0]]), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        let before = try setup.house.store(forRoom: hall.slug).room()
        let second = try create(ClosetSamples.hallPlan(), in: setup, at: date.addingTimeInterval(60))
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

    /// The room was written and the record was not: attaching again records it, and only then is it refused.
    @Test func attachingAgainRecordsAMissingAttachment() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.hallPlan(neighborCeiling: nil), in: setup)
        let hall = try addHall(record, in: setup, closets: [])
        let attachment = try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date)
        #expect(attachment == ClosetAttachment(slug: hall.slug, closetID: "closet-1", ceilingUnconfirmed: true))
        var unsaved = try setup.library.record(record.id)
        unsaved.rooms[1].attachments = nil
        try setup.library.save(unsaved)
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        #expect(!setup.library.pending(forRoom: hall.slug).unconfirmed.contains(value))
        #expect(try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date) == attachment)
        #expect(setup.library.pending(forRoom: hall.slug).unconfirmed.contains(value))
        #expect(try setup.library.record(record.id).rooms[1].attachments == [attachment])
        let store = try setup.house.store(forRoom: hall.slug)
        #expect(try store.room().closets?.count == 1)
        #expect(try store.history().count == 1)
        #expect(throws: ImportLibraryError.self) {
            try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date)
        }
    }

    /// A closet attached through one import is not recorded again through the next, whose ceiling to measure would be
    /// asked for though it was confirmed.
    @Test func aClosetAttachedThroughAnotherImportIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(ClosetSamples.hallPlan(neighborCeiling: nil), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        try setup.library.attach(1, of: first.id, toRoom: hall.slug, at: date)
        let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        try setup.library.confirm(value, forRoom: hall.slug)
        let second = try create(
            ClosetSamples.hallPlan(neighborCeiling: nil), in: setup, at: date.addingTimeInterval(60))
        #expect(try setup.library.attachTargets(for: 1, of: second.id).map(\.slug) == [hall.slug])
        #expect {
            try setup.library.attach(1, of: second.id, toRoom: hall.slug, at: date)
        } throws: { error in
            guard case ImportLibraryError.answer(.closetAlreadyAttached(_, "closet-1")) = error else { return false }
            return true
        }
        #expect(try setup.library.record(second.id).rooms[1].attachments == nil)
        #expect(!setup.library.pending(forRoom: hall.slug).unconfirmed.contains(value))
    }

    /// Without a source's ID the closet is known by its outline, so a record that failed can still be written.
    @Test func attachingAgainWithoutASourceIDRecordsAMissingAttachment() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var record = try create(ClosetSamples.hallPlan(), in: setup)
        record.rooms[0].adjoining?[0].closet.sourceUID = nil
        try setup.library.save(record)
        let hall = try addHall(record, in: setup, closets: [])
        let attachment = try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date)
        var unsaved = try setup.library.record(record.id)
        unsaved.rooms[1].attachments = nil
        try setup.library.save(unsaved)
        #expect(try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date) == attachment)
        #expect(try setup.library.record(record.id).rooms[1].attachments == [attachment])
        let store = try setup.house.store(forRoom: hall.slug)
        #expect(try store.room().closets?.map(\.sourceUID) == [nil])
        #expect(try store.history().count == 1)
        #expect(throws: ImportLibraryError.self) {
            try setup.library.attach(1, of: record.id, toRoom: hall.slug, at: date)
        }
    }

    @Test func anUnrecognizedNeighborCanBeAttached() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.hallPlan(neighbor: ("Other", "Made-up Nook")), in: setup)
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
        let first = try create(ClosetSamples.hallPlan(), in: setup)
        let hall = try addHall(first, in: setup, closets: [])
        #expect(
            setup.library.pending(forRoom: hall.slug).unconfirmed.contains(.closetCeiling(closetID: "closet-1"))
                == false)
        let second = try create(
            ClosetSamples.hallPlan(neighborCeiling: nil), in: setup, at: date.addingTimeInterval(60))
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

    /// An update keeps the question on the newer record and settles it on the others.
    @Test func confirmingACeilingCanLeaveOneRecordOut() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(ClosetSamples.hallPlan(neighborCeiling: nil), in: setup)
        let hall = try addHall(first, in: setup)
        var second = try create(
            ClosetSamples.hallPlan(neighborCeiling: nil), in: setup, at: date.addingTimeInterval(60))
        second.rooms[1].attach(ClosetAttachment(slug: hall.slug, closetID: "closet-1", ceilingUnconfirmed: true))
        try setup.library.save(second)
        try setup.library.confirmClosetCeiling("closet-1", forRoom: hall.slug, except: second.id)
        #expect(try setup.library.record(first.id).rooms[1].attachments?.map(\.ceilingUnconfirmed) == [false])
        #expect(try setup.library.record(second.id).rooms[1].attachments?.map(\.ceilingUnconfirmed) == [true])
        try setup.library.confirmClosetCeiling("closet-1", forRoom: hall.slug)
        #expect(setup.library.closetCeilings(forRoom: hall.slug).isEmpty)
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

    // MARK: A room already in the house (decision 1323)

    /// The traps plan's hall added without its closet, and the closet added as a room of its own.
    private func closetAsARoom(in setup: Setup, named name: String = "Closet") throws -> (
        record: ImportRecord, hall: String, closet: String
    ) {
        let record = try traps(in: setup)
        let hall = try addHall(record, in: setup, closets: [])
        let closet = try addCloset(record, in: setup, named: name)
        return (record, hall.slug, closet)
    }

    private func addCloset(_ record: ImportRecord, in setup: Setup, named name: String = "Closet") throws -> String {
        try setup.library.add(
            try index("Closet", in: record), of: record.id, name: name, ceilingHeight: 2.4, roomType: .other
        ).slug
    }

    private func candidates(_ slug: String, in setup: Setup) -> [HouseClosetAttach.Candidate] {
        HouseClosetAttach.candidates(for: slug, house: setup.house, imports: setup.library)
    }

    private func trash(in setup: Setup, refusal: String? = nil) -> StandInTrash {
        StandInTrash(folder: setup.directory.appending(path: "Trash"), refusal: refusal)
    }

    @Test func theClosetRoomsCandidateIsTheHall() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, hall, closet) = try closetAsARoom(in: setup)
        let found = candidates(closet, in: setup)
        #expect(found.map(\.parentSlug) == [hall])
        #expect(found.map(\.parentName) == ["Made-up Hall"])
        #expect(found.first?.gap == 0.12)
        #expect(found.first?.closet.openingIDs.count == 2)
        #expect(found.first.map { isHallCloset($0.closet) } == true)
        // Its name is only MagicPlan's type, so the closet has none.
        #expect(found.first.map { $0.closet.name == nil } == true)
    }

    @Test func aNameOfTheOwnersIsKept() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, _, closet) = try closetAsARoom(in: setup, named: "Linen closet")
        #expect(candidates(closet, in: setup).map(\.closet.name) == ["Linen closet"])
        #expect(HouseClosetAttach.isTypeAlone("Closet", type: "Closet"))
        #expect(HouseClosetAttach.isTypeAlone("Closet 2", type: "Closet"))
        #expect(HouseClosetAttach.isTypeAlone("Other 12", type: "Other"))
        #expect(HouseClosetAttach.isTypeAlone("Closet 2", type: nil))
        #expect(!HouseClosetAttach.isTypeAlone("Other", type: nil))
        #expect(!HouseClosetAttach.isTypeAlone("Closet by the door", type: "Closet"))
        #expect(!HouseClosetAttach.isTypeAlone("Closets", type: "Closet"))
        #expect(!HouseClosetAttach.isTypeAlone("Coat closet", type: "Closet"))
    }

    @Test func aRoomFromACaptureHasNoCandidates() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let room = try fixtureCatalog.room("living-rect").validated()
        let file = setup.directory.appending(path: "corner-room.json")
        let bundle = SyntheticCapture.visionBundle(
            from: room, worldFromRoom: SyntheticCapture.examplePlacement, noise: .clean, seed: 1)
        try ContractCoding.encoder.encode(bundle).write(to: file)
        let record = try setup.library.create(from: file, at: date)
        let added = try setup.library.add(
            0, of: record.id, name: "Corner", ceilingHeight: room.ceilingHeight, roomType: .other)
        #expect(candidates(added.slug, in: setup).isEmpty)
        #expect(candidates("no-such-room", in: setup).isEmpty)
    }

    @Test func roomsFromDifferentImportsAreNotCandidates() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = try create(ClosetSamples.hallPlan(), in: setup)
        try addHall(first, in: setup, closets: [])
        let second = try create(ClosetSamples.hallPlan(), in: setup, at: date.addingTimeInterval(60))
        let closet = try addCloset(second, in: setup)
        #expect(candidates(closet, in: setup).isEmpty)
    }

    @Test func attachingAddsTheClosetRecordsItAndTrashesTheRoom() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (record, hall, closet) = try closetAsARoom(in: setup)
        let contents = HouseClosetAttach.contents(of: closet, house: setup.house)
        #expect(contents == .init(layouts: 1, items: 0))
        #expect(HouseClosetAttach.removesByDefault(contents))
        let candidate = try #require(candidates(closet, in: setup).first)
        let outcome = try HouseClosetAttach.attach(
            closet, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
            trash: trash(in: setup), at: date)
        #expect(outcome == .init(closetID: "closet-1", removed: true, warnings: []))
        let store = try setup.house.store(forRoom: hall)
        #expect(try store.room().closets?.map(\.id) == ["closet-1"])
        #expect(try store.history().map(\.schemaVersion) == [HistoryEntry.closetSchemaVersion])
        #expect(try setup.house.rooms().map(\.slug) == [hall])
        #expect(
            FileManager.default.fileExists(
                atPath: setup.directory.appending(path: "Trash/\(closet).atelier/room.json").path))
        // Its found room is offered again, as after Delete Room, and says where it is attached.
        let found = try setup.library.record(record.id).rooms[try index("Closet", in: record)]
        #expect(found.status == .pending)
        #expect(
            found.attachments == [ClosetAttachment(slug: hall, closetID: "closet-1", ceilingUnconfirmed: false)])
    }

    @Test func aRoomWithItemsIsKeptByDefault() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, _, closet) = try closetAsARoom(in: setup)
        let store = try setup.house.store(forRoom: closet)
        let variant = try store.manifest().activeVariant
        var layout = try store.layout(variant: variant)
        layout.items = (1...5).map { number in
            PlacedItem(
                id: "dresser-\(number)", kind: .dresser, name: "dresser-\(number)",
                size: ItemSize(width: 0.9, depth: 0.45, height: 0.8), position: Vec2(x: 1, z: 1.5), yawDegrees: 0,
                elevation: 0, mount: .floor, locked: false, placedBy: .user, zoneID: nil, rationale: nil)
        }
        try store.save(layout: layout, variant: variant)
        let contents = HouseClosetAttach.contents(of: closet, house: setup.house)
        #expect(contents == .init(layouts: 1, items: 5))
        #expect(!HouseClosetAttach.removesByDefault(contents))
        // A layout that cannot be read may hold items.
        #expect(!HouseClosetAttach.removesByDefault(.init(layouts: 1, items: 0, unreadable: 1)))
        #expect(HouseClosetAttach.contents(of: "no-such-room", house: setup.house).unreadable == 1)
        #expect(ClosetText.contents(contents) == "1 layout, 5 items")
        #expect(ClosetText.contents(.init(layouts: 2, items: 5)) == "2 layouts, 5 items")
        #expect(
            ClosetText.contents(.init(layouts: 2, items: 1, unreadable: 1)) == "2 layouts, 1 item, 1 that can't be read"
        )
    }

    @Test func aRoomWithItsOwnClosetIsKeptByDefault() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try addHall(try traps(in: setup), in: setup)
        let contents = HouseClosetAttach.contents(of: hall.slug, house: setup.house)
        #expect(contents == .init(layouts: 1, items: 0, closets: 1))
        #expect(!HouseClosetAttach.removesByDefault(contents))
        #expect(ClosetText.contents(contents) == "1 layout, 0 items, 1 closet")
        #expect(
            ClosetText.contents(.init(layouts: 1, items: 0, unreadable: 1, closets: 2))
                == "1 layout, 0 items, 2 closets, 1 that can't be read")
    }

    @Test func repeatingTheAttachIsSafe() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (record, hall, closet) = try closetAsARoom(in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        func attach(removingRoom: Bool) throws -> HouseClosetAttach.Outcome {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: removingRoom, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        #expect(try attach(removingRoom: false) == .init(closetID: "closet-1", removed: false, warnings: []))
        #expect(try setup.house.rooms().map(\.slug) == [hall, closet])
        // Still offered, so the room can be removed later.
        #expect(candidates(closet, in: setup) == [candidate])
        #expect(try attach(removingRoom: true) == .init(closetID: "closet-1", removed: true, warnings: []))
        #expect(try attach(removingRoom: true) == .init(closetID: "closet-1", removed: true, warnings: []))
        let store = try setup.house.store(forRoom: hall)
        #expect(try store.room().closets?.count == 1)
        #expect(try store.history().count == 1)
        #expect(try setup.house.rooms().map(\.slug) == [hall])
        let found = try setup.library.record(record.id).rooms[try index("Closet", in: record)]
        #expect(found.attachments?.count == 1)
    }

    /// The closet's room as one added before decision 1040, with no `sourceUID`.
    private func dropSourceUID(ofRoom slug: String, in setup: Setup) throws {
        let store = try setup.house.store(forRoom: slug)
        let room = try store.room()
        var older = room
        older.sourceUID = nil
        try store.replaceRoom(
            with: older, expecting: room,
            recording: HistoryEntry(
                timestamp: date, variant: try store.manifest().activeVariant,
                roomAnswer: .ceilingHeight(room.ceilingHeight), actor: .user))
    }

    @Test func aRoomWithoutASourceIDCanBeAttachedAgain() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, hall, closet) = try closetAsARoom(in: setup)
        try dropSourceUID(ofRoom: closet, in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        #expect(candidate.closet.sourceUID == nil)
        for removing in [false, true] {
            // Still offered while the room is there.
            #expect(candidates(closet, in: setup) == [candidate])
            let outcome = try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: removing, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
            #expect(outcome == .init(closetID: "closet-1", removed: removing, warnings: []))
        }
        let store = try setup.house.store(forRoom: hall)
        #expect(try store.room().closets?.count == 1)
        #expect(try store.history().count == 1)
    }

    /// The closet was removed and another took its ID: the attach is made, not taken for done, and the room is not
    /// thrown away for a closet that is not there.
    @Test func aReusedIDIsNotTheClosetWithoutASourceID() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (record, hall, closet) = try closetAsARoom(in: setup)
        try dropSourceUID(ofRoom: closet, in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        func attach() throws -> HouseClosetAttach.Outcome {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        let index = try index("Closet", in: record)
        var stored = try setup.library.record(record.id)
        stored.rooms[index].attach(ClosetAttachment(slug: hall, closetID: "closet-1", ceilingUnconfirmed: true))
        try setup.library.save(stored)
        // Another closet, over part of this one, has the ID, so this one is refused and its room kept.
        let store = try setup.house.store(forRoom: hall)
        let before = try store.room()
        var other = candidate.closet
        let far = try #require(other.outline.map(\.x).max())
        other.outline = other.outline.map { $0.x == far ? Vec2(x: far - 1, z: $0.z) : $0 }
        _ = try ImportLibrary.addCloset(other, to: before, in: store, at: date)
        #expect(candidates(closet, in: setup).isEmpty)
        #expect(throws: ImportLibraryError.self) { try attach() }
        #expect(try setup.house.rooms().map(\.slug) == [hall, closet])
        // With the ID free again, the closet takes it, and its own ceiling replaces what was recorded.
        let with = try store.room()
        try store.replaceRoom(
            with: try with.answering(.removeCloset(closetID: "closet-1")), expecting: with,
            recording: HistoryEntry(
                timestamp: date, variant: try store.manifest().activeVariant,
                roomAnswer: .removeCloset(closetID: "closet-1"), actor: .user))
        #expect(try attach() == .init(closetID: "closet-1", removed: true, warnings: []))
        #expect(try store.room().closets?.first.map { isHallCloset($0) } == true)
        #expect(
            try setup.library.record(record.id).rooms[index].attachments
                == [ClosetAttachment(slug: hall, closetID: "closet-1", ceilingUnconfirmed: false)])
    }

    @Test func aCandidateOfAnotherRoomIsRefused() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, hall, closet) = try closetAsARoom(in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        #expect(candidate.slug == closet)
        #expect(throws: ImportLibraryError.closetOfAnotherRoom(closet)) {
            try HouseClosetAttach.attach(
                hall, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        #expect(try setup.house.store(forRoom: hall).room().closets == nil)
        #expect(try setup.house.rooms().map(\.slug) == [hall, closet])
    }

    /// The room stays until its attachment is recorded, and its ceiling to measure is carried to the closet.
    @Test func aFailedRecordKeepsTheRoom() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.hallPlan(neighborCeiling: nil), in: setup)
        let hall = try addHall(record, in: setup, closets: []).slug
        let closet = try addCloset(record, in: setup)
        var stored = try setup.library.record(record.id)
        // As it is while nobody has measured the room's ceiling.
        stored.rooms[1].houseUnconfirmed = [.ceiling]
        try setup.library.save(stored)
        let candidate = try #require(candidates(closet, in: setup).first)
        func attach() throws -> HouseClosetAttach.Outcome {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        let folder = setup.library.url.appending(path: record.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        let failed = try attach()
        #expect(failed.closetID == "closet-1" && !failed.removed)
        #expect(failed.warnings.count == 1)
        #expect(failed.warnings.first?.hasPrefix("The import record could not be marked: ") == true)
        #expect(try setup.house.rooms().map(\.slug) == [hall, closet])
        chmod(folder, 0o755)
        #expect(try attach() == .init(closetID: "closet-1", removed: true, warnings: []))
        #expect(
            try setup.library.record(record.id).rooms[1].attachments
                == [ClosetAttachment(slug: hall, closetID: "closet-1", ceilingUnconfirmed: true)])
        #expect(
            setup.library.pending(forRoom: hall).unconfirmed.contains(.closetCeiling(closetID: "closet-1")))
    }

    /// The same for a room without a source's ID: nothing recorded names the closet, and its outline does.
    @Test func aFailedRecordCanBeRetriedWithoutASourceID() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (record, hall, closet) = try closetAsARoom(in: setup)
        try dropSourceUID(ofRoom: closet, in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        func attach() throws -> HouseClosetAttach.Outcome {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date)
        }
        let folder = setup.library.url.appending(path: record.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        let failed = try attach()
        #expect(!failed.removed && failed.warnings.count == 1)
        chmod(folder, 0o755)
        #expect(candidates(closet, in: setup) == [candidate])
        #expect(try attach() == .init(closetID: "closet-1", removed: true, warnings: []))
        let found = try setup.library.record(record.id).rooms[try index("Closet", in: record)]
        #expect(found.attachments?.map(\.closetID) == ["closet-1"])
        let store = try setup.house.store(forRoom: hall)
        #expect(try store.room().closets?.count == 1)
        #expect(try store.history().count == 1)
    }

    @Test func aFailedTrashIsAWarning() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, hall, closet) = try closetAsARoom(in: setup)
        let candidate = try #require(candidates(closet, in: setup).first)
        let outcome = try HouseClosetAttach.attach(
            closet, to: candidate, removingRoom: true, house: setup.house, imports: setup.library,
            trash: trash(in: setup, refusal: "The volume has no Trash."), at: date)
        #expect(outcome.closetID == "closet-1" && !outcome.removed)
        #expect(
            outcome.warnings
                == [HouseError.trashFailed(slug: closet, reason: "The volume has no Trash.").description])
        #expect(try setup.house.rooms().map(\.slug) == [hall, closet])
        #expect(try setup.house.store(forRoom: hall).room().closets?.count == 1)
    }

    @Test func theSheetsWordsReadAsWritten() {
        #expect(ClosetText.attachQuestion("Closet") == "Attach Closet to a room as a closet?")
        #expect(ClosetText.alsoRemove("Closet") == "Also remove the room Closet")
        #expect(
            ClosetText.itemsStay == "Its furniture stays in that room's layouts. Place it in the closet by hand.")
        #expect(
            ClosetText.noAdjoiningRoom
                == "No room in the house adjoins this one through a door, so it stays a room of its own.")
    }

    // MARK: Built-ins (decision 1380)

    private func addMadeUpCloset(_ record: ImportRecord, in setup: Setup, features: Set<String> = []) throws -> String {
        try setup.library.add(
            1, of: record.id, name: "Made-up Closet", ceilingHeight: 2.4, roomType: .other, features: features
        ).slug
    }

    private static let unread = "Made-up Closet's plan could not be read, so its built-ins could not be checked."

    /// Leaves the import without a plan that reads.
    private func loseThePlan(of record: ImportRecord, in setup: Setup) throws {
        try Data("not a plan".utf8).write(
            to: setup.library.url.appending(path: record.id).appending(path: "plan.xml"))
    }

    private func said(_ record: ImportRecord, in setup: Setup) throws -> [String] {
        try setup.library.record(record.id).rooms[1].log.warnings.map(\.message).filter {
            $0.contains("built-in")
        }
    }

    @Test func addingARoomSaysWhatItsClosetsCabinetsAre() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        #expect(setup.library.unreadBuiltIns(in: record, at: [0, 1, 9]).isEmpty)
        let offered = setup.library.closetFeatures(of: 0, in: record.id)
        #expect(offered.map(\.foundIndex) == [1] && offered.map(\.title) == ["Made-up Closet"])
        #expect(
            offered.first?.reading.proposals.map(\.id) == [
                "1/mu-inside-1", "1/mu-inside-2", "1/mu-inside-3", "1/mu-shelf",
            ])
        #expect(offered.first?.reading.proposals.map(\.placement) == [.placed, .placed, .outsideCloset, .placed])
        #expect(offered.first?.reading.proposals.contains(where: \.isCheckedByDefault) == false)
        let added = try setup.library.addReporting(
            0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        #expect(added.builtInNotes.isEmpty && added.notAttached.isEmpty)
        #expect(try said(record, in: setup).isEmpty)
        let room = try setup.house.store(forRoom: added.room.slug).room()
        #expect(room.closets?.count == 1 && room.allFixedFeatures.isEmpty && room.schemaVersion < 12)
    }

    @Test func theLogSaysItOnce() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        let hall = try addHall(record, in: setup, closets: []).slug
        #expect(try said(record, in: setup).isEmpty)
        try loseThePlan(of: record, in: setup)
        let store = try setup.house.store(forRoom: hall)
        for _ in 1...2 {
            try setup.library.attach(1, of: record.id, toRoom: hall, at: date)
            #expect(try said(record, in: setup) == [Self.unread])
            let room = try store.room()
            let answer = RoomAnswer.removeCloset(closetID: "closet-1")
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: date, variant: "layout", roomAnswer: answer, actor: .user))
            try setup.library.detach(["closet-1"], fromRoom: hall)
        }
        // From the house, as a room of its own.
        let closet = try addMadeUpCloset(record, in: setup)
        let outcome = try HouseClosetAttach.attach(
            closet, to: try #require(candidates(closet, in: setup).first), removingRoom: false, house: setup.house,
            imports: setup.library, trash: trash(in: setup), at: date)
        #expect(outcome.builtInsLeft == Self.unread)
        #expect(try said(record, in: setup) == [Self.unread])
    }

    @Test func aClosetWithoutCabinetsSaysNothing() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.hallPlan(neighbor: ("Closet", "Made-up Closet")), in: setup)
        #expect(setup.library.unreadBuiltIns(in: record, at: [0, 1]).isEmpty)
        #expect(setup.library.closetFeatures(of: 0, in: record.id).isEmpty)
        let added = try setup.library.addReporting(
            0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        #expect(added.builtInNotes.isEmpty)
        #expect(try said(record, in: setup).isEmpty)
        #expect(ClosetText.builtInsToChoose("Made-up Closet", .none) == nil)
    }

    @Test func oneObjectReadsInTheSingular() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var export = ClosetSamples.cabinetPlan()
        export.floors[0].rooms[1].furniture.removeAll { $0.uid != "mu-inside-1" }
        let record = try create(export, in: setup)
        let one = try #require(setup.library.closetFeatures(of: 0, in: record.id).first)
        #expect(
            ClosetText.builtInsToChoose("Made-up Closet", one.reading)
                == "Made-up Closet has 1 base cabinet in its plan. Add the closet to choose it.")
        #expect(ClosetText.builtInsCome(1) == "Its 1 built-in comes with it.")
        #expect(ClosetText.builtInsCome(2) == "Its 2 built-ins come with it.")
        #expect(
            ClosetText.builtInsNotBrought("Made-up Closet", 1)
                == "Made-up Closet's 1 built-in was not brought in with it.")
    }

    // MARK: Finishes (decision 1389)

    /// A finish a person set keeps the room unless the owner says otherwise, and is named; MagicPlan's floor is neither.
    @Test func aRoomWithFinishesAPersonSetIsKeptByDefault() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let (_, _, closet) = try closetAsARoom(in: setup)
        let store = try setup.house.store(forRoom: closet)
        let oak = SurfaceFinish(kind: .wood, name: "White oak", source: .lab)
        let white = SurfaceFinish(kind: .paint, name: "Made-up White", source: .hex)
        let accent = WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .tile, source: .photo))
        let magicPlans = MagicPlanFloorTypes.finish(for: "Hardwood")
        let color = LabColor(l: 45, a: 9, b: 20)
        let painted = SurfaceFinish(kind: .wood, color: color, source: .lab)
        let papered = SurfaceFinish(
            kind: .paint, color: color, name: "Made-up White", source: .hex,
            image: SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .png))
        let cases: [(RoomSurfaces, RoomSurfaces, String?)] = [
            (RoomSurfaces(floor: magicPlans), RoomSurfaces(), nil),
            (RoomSurfaces(floor: oak), RoomSurfaces(floor: oak), "floor (wood, White oak)"),
            (
                RoomSurfaces(floor: oak, walls: white), RoomSurfaces(floor: oak, walls: white),
                "floor (wood, White oak) and walls (paint, Made-up White)"
            ),
            (
                RoomSurfaces(floor: magicPlans, walls: white, wallFinishes: [accent]),
                RoomSurfaces(walls: white, wallFinishes: [accent]),
                "walls (paint, Made-up White) and wall-2 (tile)"
            ),
            (RoomSurfaces(wallFinishes: [accent]), RoomSurfaces(wallFinishes: [accent]), "wall-2 (tile)"),
            (
                RoomSurfaces(floor: painted, walls: papered), RoomSurfaces(floor: painted, walls: papered),
                "floor (wood, with a color) and walls (paint, Made-up White, with a color and an image)"
            ),
        ]
        for (surfaces, lost, words) in cases {
            let room = try store.room()
            try store.replaceRoom(
                with: try room.answering(.surfaces(surfaces)), expecting: room,
                recording: HistoryEntry(timestamp: date, variant: "main", roomAnswer: .surfaces(surfaces), actor: .user)
            )
            let contents = HouseClosetAttach.contents(of: closet, house: setup.house)
            #expect(contents == .init(layouts: 1, items: 0, finishes: lost))
            #expect(HouseClosetAttach.removesByDefault(contents) == (words == nil))
            #expect(
                ClosetText.finishesNotKept(contents.finishes)
                    == words.map { "The closet does not take its finishes: \($0)." })
            #expect(ClosetText.contents(contents) == "1 layout, 0 items")
        }
    }

    /// Its built-ins go with it (decision 1818), so they are no reason to keep the room.
    @Test func aHouseRoomsBuiltInsComeWithIt() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        let hall = try addHall(record, in: setup, closets: []).slug
        let closet = try addMadeUpCloset(record, in: setup, features: ["mu-inside-1", "mu-inside-2"])
        let contents = HouseClosetAttach.contents(of: closet, house: setup.house)
        #expect(contents == .init(layouts: 1, items: 0, builtIns: 2))
        #expect(HouseClosetAttach.removesByDefault(contents))
        #expect(ClosetText.contents(contents) == "1 layout, 0 items, 2 built-ins")
        #expect(
            ClosetText.contents(.init(layouts: 1, items: 0, closets: 1, builtIns: 1))
                == "1 layout, 0 items, 1 built-in, 1 closet")
        let candidate = try #require(candidates(closet, in: setup).first)
        let builtIns = HouseClosetAttach.builtIns(of: candidate, house: setup.house, imports: setup.library)
        #expect(ClosetText.builtIns(builtIns) == ["Its 2 built-ins come with it."])
        #expect(builtIns.offered?.reading.proposals.map(\.id) == ["1/mu-inside-3", "1/mu-shelf"])
        let own = try setup.house.store(forRoom: closet).room().fixedFeatures
        let outcome = try HouseClosetAttach.attach(
            closet, to: candidate, removingRoom: true, features: ["1/mu-shelf"], house: setup.house,
            imports: setup.library, trash: trash(in: setup), at: date)
        #expect(outcome == .init(closetID: "closet-1", removed: true, warnings: []))
        let store = try setup.house.store(forRoom: hall)
        let held = try #require(try store.room().closets?.first?.fixedFeatures)
        #expect(held.map(\.id) == ["baseCabinet-1", "baseCabinet-2", "shelving-1"])
        #expect(held.map(\.sourceUID) == ["mu-inside-1", "mu-inside-2", "mu-shelf"])
        for (one, other) in zip(own, held) {
            #expect(other.footprint.center.distance(to: one.footprint.center + Vec2(x: 6.12, z: 0)) < 1e-3)
            #expect(other.footprint.width == one.footprint.width && other.height == one.height)
        }
        // One line of the history says the closet and what is built into it.
        #expect(try store.history().count == 1)
        #expect(
            FileManager.default.fileExists(
                atPath: setup.directory.appending(path: "Trash/\(closet).atelier/room.json").path))
    }

    /// The plan's built-ins are offered beside the room's own only when the plan has more than the room took.
    @Test func thePlansBuiltInsAreOfferedWhenTheyAreMore() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var export = ClosetSamples.cabinetPlan()
        export.floors[0].rooms[1].furniture.removeAll { !["mu-inside-1", "mu-inside-2"].contains($0.uid) }
        let record = try create(export, in: setup)
        _ = try addHall(record, in: setup, closets: [])
        let closet = try addMadeUpCloset(record, in: setup, features: ["mu-inside-1"])
        let candidate = try #require(candidates(closet, in: setup).first)
        let builtIns = { HouseClosetAttach.builtIns(of: candidate, house: setup.house, imports: setup.library) }
        #expect(builtIns().offered?.reading.proposals.map(\.id) == ["1/mu-inside-2"])
        #expect(throws: ImportLibraryError.unknownFeature("1/mu-inside-1")) {
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: false, features: ["1/mu-inside-1"], house: setup.house,
                imports: setup.library, trash: trash(in: setup), at: date)
        }
        let store = try setup.house.store(forRoom: closet)
        let room = try store.room()
        var second = try #require(
            setup.library.features(of: 1, in: record.id).proposals.last?.feature)
        second.id = "baseCabinet-2"
        let answer = RoomAnswer.setFixedFeatures([second])
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: date, variant: "layout", roomAnswer: answer, actor: .user))
        #expect(builtIns().offered == nil && builtIns().carried.count == 2)
        let outcome = try HouseClosetAttach.attach(
            closet, to: candidate, removingRoom: false, house: setup.house, imports: setup.library,
            trash: trash(in: setup), at: date)
        #expect(outcome.builtInsLeft == nil && !outcome.removed)
    }

    /// What a closet cannot hold stays with the room, which is then kept unless the owner says otherwise, and so does
    /// what a closet already there lacks (decision 1818).
    @Test func aHouseRoomsFireplaceStaysWithIt() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        let hall = try addHall(record, in: setup, closets: []).slug
        let closet = try addMadeUpCloset(record, in: setup)
        let store = try setup.house.store(forRoom: closet)
        let finish = SurfaceFinish(kind: .paint, name: "Made-up White", source: .hex)
        let fireplace = FixedFeature(
            id: "fireplace-1", kind: .fireplace,
            footprint: OrientedBox(center: Vec2(x: 1, z: 2.8), width: 1, depth: 0.4, yawDegrees: 180), height: 1,
            blocksFloor: true, origin: .annotated)
        var cabinet = FixedFeature(
            id: "tallCabinet-1", kind: .tallCabinet,
            footprint: OrientedBox(center: Vec2(x: 1.7, z: 1), width: 0.6, depth: 0.6, yawDegrees: 270), height: 2.1,
            blocksFloor: true, origin: .annotated)
        cabinet.bodyFinish = finish
        let room = try store.room()
        var built = room
        built.fixedFeatures = [fireplace, cabinet]
        try store.replaceRoom(
            with: try built.validated(), expecting: room,
            recording: HistoryEntry(
                timestamp: date, variant: "layout", roomAnswer: .setFixedFeatures([fireplace, cabinet]), actor: .user))
        let candidate = try #require(candidates(closet, in: setup).first)
        let builtIns = HouseClosetAttach.builtIns(of: candidate, house: setup.house, imports: setup.library)
        #expect(builtIns.left == [.init(featureID: "fireplace-1", why: "a closet can't hold a fireplace")])
        #expect(
            ClosetText.builtIns(builtIns) == [
                "Its 1 built-in comes with it.",
                "fireplace-1 does not come with it: a closet can't hold a fireplace.",
            ])
        let contents = HouseClosetAttach.contents(of: closet, house: setup.house)
        #expect(!HouseClosetAttach.removesByDefault(contents, left: builtIns.left))
        let attach = { (removing: Bool) in
            try HouseClosetAttach.attach(
                closet, to: candidate, removingRoom: removing, house: setup.house, imports: setup.library,
                trash: trash(in: setup), at: date
            ).builtInsLeft
        }
        #expect(
            try attach(false)
                == "fireplace-1 was not brought in: a closet can't hold a fireplace. It stays in the room Made-up Closet."
        )
        let held = try #require(try setup.house.store(forRoom: hall).room().closets?.first?.fixedFeatures)
        #expect(held.map(\.id) == ["tallCabinet-1"] && held.first?.bodyFinish == finish)
        // Attached again, the closet has the cabinet already.
        #expect(
            try attach(true)
                == "fireplace-1 was not brought in: Made-up Hall already has this closet, without it. It stays in "
                + "Made-up Closet's package, in the Trash.")
        #expect(try setup.house.store(forRoom: hall).room().closets?.first?.fixedFeatures == held)
    }

    /// A plan that cannot be read, or that iCloud has not brought, is not a closet without cabinets.
    @Test func aPlanThatCannotBeReadIsSaid() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        let file = setup.library.url.appending(path: record.id).appending(path: "plan.xml")
        let stored = try Data(contentsOf: file)
        try Data("not a plan".utf8).write(to: file)
        let unread = Self.unread
        #expect(setup.library.unreadBuiltIns(in: record, at: [1]) == [1: unread])
        let added = try setup.library.addReporting(
            0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        #expect(added.builtInNotes == [unread] && added.notAttached.isEmpty)
        #expect(try said(record, in: setup) == [unread])
        let closet = try addMadeUpCloset(record, in: setup)
        let candidate = HouseClosetAttach.Candidate(
            slug: closet, parentSlug: added.room.slug, parentName: "Made-up Hall",
            closet: Closet(id: "", outline: [], ceilingHeight: 2.4, openingIDs: []), gap: 0.12)
        #expect(
            HouseClosetAttach.builtIns(of: candidate, house: setup.house, imports: setup.library).unread == unread)
        try FileManager.default.removeItem(at: file)
        #expect(setup.library.unreadBuiltIns(in: record, at: [1]) == [1: unread])
        // Read by the time it is attached to another room, there is nothing to say.
        try stored.write(to: file)
        #expect(setup.library.unreadBuiltIns(in: record, at: [1]).isEmpty)
        let store = try setup.house.store(forRoom: added.room.slug)
        let room = try store.room()
        let answer = RoomAnswer.removeCloset(closetID: "closet-1")
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: date, variant: "layout", roomAnswer: answer, actor: .user))
        try setup.library.attach(1, of: record.id, toRoom: added.room.slug, at: date)
        #expect(try said(record, in: setup).isEmpty)
    }

    /// The note is about an attachment, so it goes with the last one: the closet taken off, or the room deleted.
    @Test func theNoteGoesWithTheLastAttachment() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let created = try create(ClosetSamples.cabinetPlan(), in: setup)
        let id = created.id
        try loseThePlan(of: created, in: setup)
        let hall = try addHall(try setup.library.record(id), in: setup).slug
        var record = try setup.library.record(id)
        #expect(try said(record, in: setup) == [Self.unread])
        let attached = record
        record.rooms[1].attach(ClosetAttachment(slug: "made-up-den", closetID: "closet-4", ceilingUnconfirmed: false))
        try setup.library.save(record)
        try setup.library.detach(["closet-4"], fromRoom: "made-up-den")
        #expect(try said(record, in: setup) == [Self.unread])
        try setup.library.detach(["closet-1"], fromRoom: hall)
        #expect(try said(record, in: setup).isEmpty)
        #expect(try setup.library.record(id).rooms[1].attachments == nil)
        try setup.library.save(attached)
        _ = try setup.library.release(hall)
        #expect(try said(record, in: setup).isEmpty)
    }

    /// Two closets with cabinets added with their room: both are said, each in its own log (decision 1380).
    @Test func twoClosetsWithCabinetsAreBothSaid() throws {
        let setup = try setUp()
        defer { setup.remove() }
        var export = ClosetSamples.cabinetPlan()
        export.floors[0].rooms[0].items.append(
            Export.ItemSpec(element: .door, symbolID: "doorhinged", wallIndex: 3, u: 0.5, width: 0.8, uid: "west-1"))
        var pantry = export.floors[0].rooms[1]
        pantry.label = "Made-up Pantry"
        pantry.uid = "made-up-pantry"
        pantry.origin = Vec2(x: -2.12, z: 0)
        pantry.furniture = [
            .plain("basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 0.3, z: 2.7), uid: "mu-pantry")
        ]
        export.floors[0].rooms.append(pantry)
        let record = try create(export, in: setup)
        let added = try setup.library.addReporting(
            0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        #expect(added.notAttached.isEmpty && added.builtInNotes.isEmpty)
        #expect(try setup.house.store(forRoom: added.room.slug).room().closets?.count == 2)
        let offered = setup.library.closetFeatures(of: 0, in: record.id)
        #expect(offered.map(\.title).sorted() == ["Made-up Closet", "Made-up Pantry"])
        // Unread, each says so in its own log.
        let other = try create(export, in: setup)
        try loseThePlan(of: other, in: setup)
        let unread = try setup.library.addReporting(
            0, of: other.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: nil)
        let pantryUnread = Self.unread.replacingOccurrences(of: "Closet", with: "Pantry")
        #expect(unread.builtInNotes.sorted() == [Self.unread, pantryUnread])
        let logs = try setup.library.record(other.id).rooms.map { room in
            room.log.warnings.map(\.message).filter { $0.contains("built-in") }
        }
        #expect(logs == [[], [Self.unread], [pantryUnread]])
    }

    /// An update's review and Find Built-Ins offer them under each closet the room holds, all unchecked (decision 1815).
    @Test func anUpdateSaysWhatTheClosetHolds() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        let hall = try addHall(record, in: setup).slug
        let finder = try BuiltInsFinder.review(forRoom: hall, house: setup.house)
        let offered = try #require(finder.plan.closetFeatures.first)
        #expect(finder.plan.closetFeatures.count == 1 && finder.plan.proposals.isEmpty)
        #expect(offered.closetID == "closet-1" && offered.title == "Made-up Closet")
        #expect(offered.plan.proposals.count == 4 && offered.plan.accepted.isEmpty)
        #expect(RoomUpdateText.hasFeatureChoices(finder.plan))
        let parts = RoomUpdateText.sections(finder).first?.parts ?? []
        #expect(parts.first?.hasPrefix("In Made-up Closet: Base cabinet") == true)
        #expect(parts.contains("The plan has no built-ins in this room."))
        let newer = try create(ClosetSamples.cabinetPlan(), in: setup, at: date.addingTimeInterval(86_400))
        let review = try RoomUpdater.review(
            record: newer, match: RoomUpdateMatch(foundIndex: 0, slug: hall, how: .sourceUID), house: setup.house)
        let lines = try #require(
            RoomUpdateText.sections(review).first { $0.label == RoomUpdateText.featuresLabel }?.parts)
        #expect(lines.count == 4 && lines.allSatisfy { $0.hasPrefix("In Made-up Closet: ") }, "\(lines)")
        #expect(lines.contains { $0.hasSuffix("outside the closet, so not brought in") }, "\(lines)")
        #expect(review.plan.proposals.isEmpty && RoomUpdateText.removals(review.plan).isEmpty)
        #expect(review.plan.room.closets?.count == 1 && review.plan.room.allFixedFeatures.isEmpty)
    }
}
