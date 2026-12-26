import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `RoomImport` and `ImportLibrary`: files read into rooms found, kept under the house's `imports/`, and added to the
/// house one at a time (decision 360). Made-up files only.
struct ImportLibraryTests {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func fixture(_ name: String) throws -> Room {
        try fixtureCatalog.room(name).validated()
    }

    /// A house and a folder holding a made-up `plan.xml` (with the traps when asked) and an unrelated file.
    private func setUp(traps: Bool = false) throws -> (directory: URL, house: House, plan: URL) {
        let directory = try temporaryDirectory()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let plan = directory.appending(path: "export")
        let rooms = [try fixture("living-rect"), try fixture("bedroom-rect")]
        try (traps ? SyntheticMagicPlanExport.withTraps(rooms) : .row(of: rooms)).write(to: plan)
        try Data("made up".utf8).write(to: plan.appending(path: "notes.txt"))
        return (directory, house, plan)
    }

    @Test func aMagicPlanFolderIsRead() throws {
        let (directory, _, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = try RoomImport.read(plan, at: date)
        #expect(result.kind == .magicPlan)
        #expect(result.rooms.map(\.name) == ["Living Room", "Bedroom"])
        #expect(result.rooms.allSatisfy { $0.floor == "Floor 1" && $0.ceilingSource == "from the room" })
        #expect(result.rooms[0].proposals.swings["door-1"] != nil)
        #expect(result.rooms[0].proposals.roomType == .livingRoom)
        #expect(result.files.map(\.name) == ["plan.xml"])
    }

    @Test func aPlanFileIsRead() throws {
        let (directory, _, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = try RoomImport.read(plan, at: date)
        let file = try RoomImport.read(plan.appending(path: "plan.xml"), at: date)
        #expect(file.rooms == folder.rooms)
    }

    @Test func aVisionCaptureIsRead() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "corner-room.json")
        let bundle = SyntheticCapture.visionBundle(
            from: try fixture("living-l-shaped"), worldFromRoom: SyntheticCapture.examplePlacement, noise: .clean,
            seed: 1)
        try ContractCoding.encoder.encode(bundle).write(to: url)
        let result = try RoomImport.read(url, at: date)
        #expect(result.kind == .visionPro)
        #expect(result.rooms.map(\.name) == ["corner-room"])
        #expect(result.rooms[0].floor == nil && result.rooms[0].proposals == .none)
        #expect(result.rooms[0].room.provenance.source == .visionPro)
    }

    @Test func aRoomPlanCaptureIsRead() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "bedroom-scan.json")
        let capture = SyntheticCapture.roomPlan(
            from: try fixture("bedroom-rect"), worldFromRoom: SyntheticCapture.examplePlacement, noise: .clean, seed: 1)
        try ContractCoding.encoder.encode(capture).write(to: url)
        let result = try RoomImport.read(url, at: date)
        #expect(result.kind == .roomPlan)
        #expect(result.rooms.map(\.name) == ["bedroom-scan"])
    }

    @Test func aMeshesFileIsRefused() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Refused by its name before reading, even when it cannot be read.
        let byName = directory.appending(path: "room-meshes.json")
        try Data("{}".utf8).write(to: byName)
        chmod(byName.path, 0o000)
        defer { chmod(byName.path, 0o644) }
        #expect(throws: RoomImportError.meshesFile) { try RoomImport.read(byName, at: date) }
        let byKey = directory.appending(path: "room.json")
        try Data(#"{"meshes": [], "roomAnchors": [], "planes": []}"#.utf8).write(to: byKey)
        #expect(throws: RoomImportError.meshesFile) { try RoomImport.read(byKey, at: date) }
    }

    @Test func somethingElseIsUnrecognized() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "hello.json")
        try Data(#"{"hello": 1}"#.utf8).write(to: url)
        #expect {
            try RoomImport.read(url, at: date)
        } throws: { error in
            guard case RoomImportError.unrecognized(let vision, let roomPlan) = error else { return false }
            return !vision.isEmpty && !roomPlan.isEmpty
        }
    }

    @Test func aRecordKeepsTheFileRead() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let record = try ImportLibrary(house: house).create(from: plan, at: date)
        #expect(record.id == "20260921-141320")
        let folder = house.url.appending(path: "imports/\(record.id)")
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["import.json", "plan.xml"])
        #expect(!record.id.contains("export"))
        #expect(record.rooms.allSatisfy { !($0.room.provenance.notes ?? "").contains("export") })
        #expect(record.sourceName == "export")
        let second = try ImportLibrary(house: house).create(from: plan, at: date)
        #expect(second.id == "20260921-141320-2")
        #expect(ImportLibrary(house: house).records().records.count == 2)
    }

    @Test func addingARoomPutsItInTheHouse() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let added = try library.add(0, of: record.id, name: "Front Room", ceilingHeight: 2.6, roomType: .livingRoom)
        #expect(added.slug == "front-room")
        #expect(try house.rooms().map(\.slug) == ["front-room"])
        let room = try house.store(forRoom: "front-room").room()
        #expect(room.ceilingHeight == 2.6 && room.walls.allSatisfy { $0.height == 2.6 })
        #expect(room.roomType == .livingRoom && room.name == "Front Room" && room.id == "front-room")
        #expect(try library.record(record.id).rooms[0].status == .added(slug: "front-room"))
        #expect(try library.record(record.id).progress == "1 of 2 added")
    }

    @Test func anAddedRoomsProposalsAreFound() throws {
        let (directory, house, plan) = try setUp(traps: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let hall = try #require(record.rooms.firstIndex { $0.name == "Made-up Hall" })
        try library.add(hall, of: record.id, name: "Hall", ceilingHeight: 2.5, roomType: .other)
        let pending = library.pending(forRoom: "hall")
        #expect(!pending.proposals.swings.isEmpty)
        #expect(pending.unconfirmed.contains(.ceiling))
        let window = try #require(pending.unconfirmed.first { if case .height = $0 { true } else { false } })
        try library.confirm(window, forRoom: "hall")
        #expect(!library.pending(forRoom: "hall").unconfirmed.contains(window))
        #expect(library.pending(forRoom: "nobody").proposals == .none)
        #expect(library.pending(forRoom: "nobody").unconfirmed.isEmpty)
    }

    @Test func aChangedCeilingIsNoLongerUnconfirmed() throws {
        let (directory, house, plan) = try setUp(traps: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let hall = try #require(record.rooms.firstIndex { $0.name == "Made-up Hall" })
        try library.add(hall, of: record.id, name: "Hall", ceilingHeight: 2.6, roomType: .other)
        #expect(!library.pending(forRoom: "hall").unconfirmed.contains(.ceiling))
    }

    @Test func twoRoomsOfOneLabelGetTheirOwnIDs() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let first = try library.create(from: plan, at: date)
        let second = try library.create(from: plan, at: date)
        try library.add(1, of: first.id, name: "Bedroom", ceilingHeight: 2.44, roomType: .bedroom)
        try library.add(1, of: second.id, name: "Bedroom", ceilingHeight: 2.44, roomType: .bedroom)
        #expect(try house.store(forRoom: "bedroom").room().id == "bedroom")
        #expect(try house.store(forRoom: "bedroom-2").room().id == "bedroom-2")
    }

    @Test func theSheetsHeightHasTheChecklistsBounds() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        #expect {
            try library.add(0, of: record.id, name: "Low", ceilingHeight: 1.5, roomType: .unspecified)
        } throws: { error in
            if case ImportLibraryError.answer(.ceilingOutOfRange) = error { true } else { false }
        }
        #expect(try house.rooms().isEmpty)
    }

    @Test func aRoomIsAddedOnce() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        try library.add(0, of: record.id, name: "Living", ceilingHeight: 2.44, roomType: .unspecified)
        #expect(throws: ImportLibraryError.alreadyAdded(0)) {
            try library.add(0, of: record.id, name: "Living", ceilingHeight: 2.44, roomType: .unspecified)
        }
    }

    @Test func aRoomWithProblemsIsNotAdded() throws {
        let (directory, house, plan) = try setUp(traps: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let laundry = try #require(record.rooms.firstIndex { $0.name == "Made-up Laundry" })
        #expect(!record.rooms[laundry].canAdd)
        #expect {
            try library.add(laundry, of: record.id, name: "Laundry", ceilingHeight: 2.0, roomType: .other)
        } throws: { error in
            if case ImportLibraryError.roomDoesNotValidate = error { true } else { false }
        }
        let fixed = try library.fix(laundry, of: record.id, with: .ceilingHeight(3.0))
        #expect(fixed.issues.isEmpty && fixed.canAdd)
        #expect(try library.record(record.id).rooms[laundry].room.ceilingHeight == 3.0)
        let added = try library.add(laundry, of: record.id, name: "Laundry", ceilingHeight: 3.0, roomType: .other)
        #expect(try house.store(forRoom: added.slug).room().ceilingHeight == 3.0)
    }

    @Test func fixingWithAMeasurementSettlesItsValue() throws {
        let (directory, house, plan) = try setUp(traps: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        let laundry = try #require(record.rooms.firstIndex { $0.name == "Made-up Laundry" })
        let window = try #require(record.rooms[laundry].room.openings.first { $0.kind == .window })
        #expect(record.rooms[laundry].unconfirmed.contains(.sill(openingID: window.id)))
        let fixed = try library.fix(
            laundry, of: record.id, with: .measurement(openingID: window.id, sillHeight: 0.5, height: nil))
        #expect(fixed.issues.isEmpty)
        #expect(!fixed.unconfirmed.contains(.sill(openingID: window.id)))
    }

    @Test func skippingMarksTheRoom() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        let record = try library.create(from: plan, at: date)
        try library.skip(1, of: record.id)
        #expect(try library.record(record.id).rooms[1].status == .skipped)
    }

    @Test func aNewerRecordIsRefused() throws {
        let (directory, house, plan) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        try library.create(from: plan, at: date)
        let newer = library.url.appending(path: "20990101-000000")
        try FileManager.default.createDirectory(at: newer, withIntermediateDirectories: true)
        try Data(#"{"schemaVersion": 4}"#.utf8).write(to: newer.appending(path: "import.json"))
        let listing = library.records()
        #expect(listing.records.count == 1)
        #expect(listing.problems.count == 1)
        #expect(
            listing.problems[0].words.contains("newer version of Drawing Room")
                && listing.problems[0].detail?.contains("newer than version 3") == true)
    }

    @Test func aFixKeepsTheProblemsFoundWhileReading() throws {
        let (directory, house, plan) = try setUp(traps: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = ImportLibrary(house: house)
        var record = try library.create(from: plan, at: date)
        let laundry = try #require(record.rooms.firstIndex { $0.name == "Made-up Laundry" })
        record.rooms[laundry].issues.insert(
            ValidationIssue(path: "/import", problem: "A doorhinged has no width, so it was left out."), at: 0)
        let file = library.url.appending(path: "\(record.id)/import.json")
        try (ContractCoding.encoder.encode(record) + Data("\n".utf8)).write(to: file)
        let fixed = try library.fix(laundry, of: record.id, with: .ceilingPeak(2.6))
        #expect(fixed.issues.map(\.path) == ["/import"])
        #expect(!fixed.canAdd)
    }
}
