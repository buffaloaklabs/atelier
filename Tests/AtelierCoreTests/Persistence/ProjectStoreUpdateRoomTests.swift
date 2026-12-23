import Foundation
import Testing

@testable import AtelierCore

/// `ProjectStore.updateRoom(_:)`: a room updated from a newer plan and its repaired variants added in one operation, all
/// or nothing (decision 1047).
struct ProjectStoreUpdateRoomTests {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// A package of `living-rect` with `good` as `main` and a variant `window-view` whose zone faces `window-1`.
    private func project(faults: RoomUpdateFaults = .none) throws -> (directory: URL, store: ProjectStore, room: Room) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let catalog = try FixtureCatalog()
        let room = try catalog.room("living-rect").validated()
        let url = directory.appendingPathComponent("Living.atelier")
        _ = try ProjectStore.create(at: url, name: "Living", room: room)
        let store = ProjectStore(url: url, posix: .system, faults: faults)
        let good = try catalog.layout(room: "living-rect", variant: "good")
        try store.save(layout: good, variant: "main")
        var view = good
        view.zones = [Zone(id: "view", purpose: .reading, focalPoint: .opening(id: "window-1"))]
        view.items = view.items.map { item in
            var item = item
            item.zoneID = nil
            return item
        }
        try store.addVariant(named: "window-view", layout: view)
        return (directory, store, try store.room())
    }

    /// The room with `window-1` gone and a ceiling 5 cm higher: `window-view`'s zone no longer validates in it.
    private func updated(_ room: Room) -> Room {
        var next = room
        next.openings.removeAll { $0.id == "window-1" }
        next.ceilingHeight += 0.05
        for index in next.walls.indices { next.walls[index].height = next.ceilingHeight }
        next.sourceUID = "made-up-room"
        return next
    }

    private func write(
        _ room: Room, expected: Room, variants: [(String, Layout)], active: String? = nil,
        importID: String = "20261217-120000"
    ) -> RoomUpdateWrite {
        RoomUpdateWrite(
            room: room, expected: expected, variants: variants.map { .init(name: $0.0, layout: $0.1) },
            activeVariant: active,
            record: RoomUpdateRecord(
                importID: importID, foundRoom: "Made-up Living", floor: "Made-up Floor", sourceUID: room.sourceUID,
                beforeFile: "", addedVariants: []),
            historyVariant: "main", timestamp: date)
    }

    /// Every file of the package but its lock, by path, with its bytes.
    private func snapshot(_ store: ProjectStore) throws -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = try #require(FileManager.default.enumerator(atPath: store.url.path))
        while let path = enumerator.nextObject() as? String {
            let url = store.url.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue,
                path != ".lock"
            else { continue }
            files[path] = try Data(contentsOf: url)
        }
        return files
    }

    /// A layout to save as a new variant: `main`'s, which validates in the updated room.
    private func copy(of layout: Layout) -> Layout {
        layout
    }

    @Test func anUpdateWritesTheRoomTheVariantsTheBeforeFileAndTheLine() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store)
        let next = updated(room)
        let repaired = copy(of: try store.layout(variant: "main"))
        let result = try store.updateRoom(
            write(next, expected: room, variants: [("window-view-updated", repaired)], active: "window-view-updated"))
        #expect(try store.room() == next.validated())
        #expect(result.beforeFile == "room-before-20261217-120000.json")
        #expect(try Data(contentsOf: store.url.appendingPathComponent(result.beforeFile)) == earlier["room.json"])
        let manifest = try store.manifest()
        #expect(manifest.variants.map(\.name) == ["main", "window-view", "window-view-updated"])
        #expect(manifest.activeVariant == "window-view-updated")
        #expect(result.variants.map(\.name) == ["window-view-updated"])
        // The old variants' files are never written, and the old view stays, invalid, beside its copy.
        let after = try snapshot(store)
        for (path, data) in earlier where path.hasPrefix("designs/") { #expect(after[path] == data, "\(path)") }
        #expect(throws: ProjectStoreError.self) { try store.layout(variant: "window-view") }
        #expect(try store.layout(variant: "window-view-updated").items == repaired.items)
        let line = try #require(try store.history().last)
        #expect(line.schemaVersion == 12)
        #expect(
            line.roomUpdate
                == RoomUpdateRecord(
                    importID: "20261217-120000", foundRoom: "Made-up Living", floor: "Made-up Floor",
                    sourceUID: "made-up-room", beforeFile: result.beforeFile, addedVariants: ["window-view-updated"]))
    }

    @Test func replaceRoomRefusesWhatUpdateRoomAllows() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let line = HistoryEntry(timestamp: date, variant: "main", roomAnswer: .ceilingHeight(2.5), actor: .user)
        #expect {
            try store.replaceRoom(with: updated(room), expecting: room, recording: line)
        } throws: { error in
            if case .layoutInvalidated(let variant, _) = error as? ProjectStoreError {
                variant == "window-view"
            } else {
                false
            }
        }
        try store.updateRoom(write(updated(room), expected: room, variants: []))
    }

    @Test func aRoomChangedMeanwhileIsRefusedAndNothingWritten() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store)
        var stale = room
        stale.name = "Something else"
        #expect(throws: ProjectStoreError.roomChanged) {
            try store.updateRoom(write(updated(room), expected: stale, variants: []))
        }
        #expect(try snapshot(store) == earlier)
    }

    @Test func aTakenNameIsRefusedAndNothingWritten() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store)
        let layout = copy(of: try store.layout(variant: "main"))
        #expect(throws: ProjectStoreError.variantExists(name: "main")) {
            try store.updateRoom(write(updated(room), expected: room, variants: [("main", layout)]))
        }
        #expect(throws: ProjectStoreError.variantExists(name: "twice")) {
            try store.updateRoom(
                write(updated(room), expected: room, variants: [("twice", layout), ("twice", layout)]))
        }
        #expect(try snapshot(store) == earlier)
    }

    @Test func anInvalidLayoutOrRoomIsRefused() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store)
        var bad = copy(of: try store.layout(variant: "main"))
        bad.items[0].size.width = -1
        #expect(throws: ProjectStoreError.self) {
            try store.updateRoom(write(updated(room), expected: room, variants: [("bad", bad)]))
        }
        var other = updated(room)
        other.id = "another-room"
        #expect(throws: ProjectStoreError.roomIDChanged(expected: room.id, found: "another-room")) {
            try store.updateRoom(write(other, expected: room, variants: []))
        }
        #expect(try snapshot(store) == earlier)
    }

    @Test(arguments: [
        RoomUpdateFaults.Step.beforeFile, .room, .variant(0), .variant(1), .manifest, .history,
    ])
    func aFailurePartWayLeavesEveryFileAsItWas(step: RoomUpdateFaults.Step) throws {
        let failure = ProjectStoreError.unwritable(path: "made-up", reason: "made-up failure")
        let (directory, store, room) = try project(faults: RoomUpdateFaults { $0 == step ? failure : nil })
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store)
        let layout = copy(of: try store.layout(variant: "main"))
        #expect(throws: failure) {
            try store.updateRoom(
                write(
                    updated(room), expected: room, variants: [("first", layout), ("second", layout)], active: "first"))
        }
        #expect(try snapshot(store) == earlier)
        #expect(try store.room() == room)
    }

    /// After a failed undo (decision 1051): every file kept, the before file holding the earlier room's bytes, and
    /// every variant the manifest names still has its file.
    @Test(arguments: [RoomUpdateFaults.Step.undoManifest, .undoRoom])
    func anUndoThatFailsKeepsEveryFile(undo: RoomUpdateFaults.Step) throws {
        let failure = ProjectStoreError.unwritable(path: "made-up", reason: "made-up failure")
        let (directory, store, room) = try project(
            faults: RoomUpdateFaults { $0 == .history || $0 == undo ? failure : nil })
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlierRoom = try snapshot(store)["room.json"]
        let layout = try store.layout(variant: "main")
        var thrown: ProjectStoreError?
        do {
            try store.updateRoom(write(updated(room), expected: room, variants: [("copy", layout)], active: "copy"))
        } catch {
            thrown = error as? ProjectStoreError
        }
        guard case .unconfirmedUpdate(let first, let files) = thrown else {
            Issue.record("not unconfirmed: \(String(describing: thrown))")
            return
        }
        #expect(first == failure)
        #expect(files.contains("room-before-20261217-120000.json: kept"))
        #expect(files.contains("designs/copy.json: kept"))
        let after = try snapshot(store)
        #expect(after["room-before-20261217-120000.json"] == earlierRoom)
        let manifest = try ContractCoding.decoder.decode(
            ProjectManifest.self, from: try #require(after["project.json"]))
        for variant in manifest.variants { #expect(after[variant.file] != nil, "\(variant.file)") }
        #expect(after["designs/copy.json"] != nil)
        if undo == .undoRoom {
            // The manifest was put back; the room could not be.
            #expect(!manifest.variants.contains { $0.name == "copy" })
            #expect(after["room.json"] != earlierRoom)
        } else {
            #expect(manifest.variants.contains { $0.name == "copy" })
            #expect(after["room.json"] == earlierRoom)
        }
    }

    @Test func anUnconfirmedAppendIsCutAwayOnRollback() throws {
        // The history's flush fails and so does its own truncate: the append is unconfirmed, the line maybe on disk.
        var calls = POSIXCalls.system
        calls.fsync = { _ in
            errno = EIO
            return -1
        }
        calls.ftruncate = { _, _ in
            errno = EIO
            return -1
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let catalog = try FixtureCatalog()
        let room = try catalog.room("living-rect").validated()
        let url = directory.appendingPathComponent("Living.atelier")
        let plain = try ProjectStore.create(at: url, name: "Living", room: room)
        try plain.save(layout: try catalog.layout(room: "living-rect", variant: "good"), variant: "main")
        let earlier = try snapshot(plain)
        let store = ProjectStore(url: url, posix: calls)
        #expect(throws: ProjectStoreError.self) {
            try store.updateRoom(write(updated(room), expected: room, variants: []))
        }
        #expect(try snapshot(plain) == earlier)
        #expect(try plain.history().isEmpty)
    }

    @Test func aSecondUpdateFromOneImportNumbersTheBeforeFile() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try store.updateRoom(write(updated(room), expected: room, variants: []))
        let current = try store.room()
        var again = current
        again.ceilingHeight += 0.01
        for index in again.walls.indices { again.walls[index].height = again.ceilingHeight }
        let second = try store.updateRoom(write(again, expected: current, variants: []))
        #expect(first.beforeFile == "room-before-20261217-120000.json")
        #expect(second.beforeFile == "room-before-20261217-120000-2.json")
    }

    @Test func theLineRoundTripsAndAnOlderBuildRefusesIt() throws {
        let line = HistoryEntry(
            timestamp: date, variant: "main",
            roomUpdate: RoomUpdateRecord(
                importID: "20261217-120000", foundRoom: "Made-up Living", floor: nil, sourceUID: nil,
                beforeFile: "room-before-20261217-120000.json", addedVariants: ["good-updated"]),
            actor: .user)
        let data = try ContractCoding.encoder.encode(line)
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
        #expect(
            JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
            )
            .isEmpty)
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "line", found: 12, supported: 11)) {
            _ = try store.decode(HistoryEntry.self, from: data, file: "line", supported: 11)
        }
    }

    // MARK: Furniture in a closet that goes or changes (decision 1462)

    /// The made-up hall with its closet, an empty `main` and a variant `dressed` with a dresser in the closet.
    private func hall() throws -> (directory: URL, store: ProjectStore, room: Room) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Hall.atelier"), name: "Hall", room: ClosetSamples.hallWithCloset())
        var layout = try store.layout(variant: "main")
        layout.items = [ClosetSamples.dresser(at: Vec2(x: 7.5, z: 1.5))]
        try store.addVariant(named: "dressed", layout: layout)
        return (directory, store, try store.room())
    }

    @Test func updateRoomRefusesAnItemThatEnteredAGoneCloset() throws {
        let (directory, store, room) = try hall()
        defer { try? FileManager.default.removeItem(at: directory) }
        var next = room
        next.closets = nil
        let earlier = try snapshot(store)
        func update(_ items: [String: [String: [String]]], unread: [String] = []) -> RoomUpdateWrite {
            var update = write(next, expected: room, variants: [])
            update.closetItems = items
            update.unreadVariants = unread
            return update
        }
        // Seen in no layout, in another layout, and with another item in this one.
        for seen in [[:], ["main": ["dresser-9"]], ["dressed": ["dresser-1"]]] as [[String: [String]]] {
            #expect(throws: ProjectStoreError.variantsChanged) { try store.updateRoom(update(["closet-1": seen])) }
        }
        #expect(try snapshot(store) == earlier)
        // A layout that cannot be read is passed over only when the review could not read it either.
        let file = store.url.appendingPathComponent("designs/dressed.json")
        try Data("not a layout".utf8).write(to: file)
        #expect(throws: ProjectStoreError.variantsChanged) { try store.updateRoom(update(["closet-1": [:]])) }
        #expect(try store.room() == room)
        try store.updateRoom(update(["closet-1": [:]], unread: ["dressed"]))
        #expect(try store.room().closets == nil)
    }

    /// The items the review saw, all of them or fewer.
    @Test(arguments: [["dresser-9"], ["bench-1", "dresser-9"]])
    func updateRoomTakesAClosetWhoseItemsWereSeen(seen: [String]) throws {
        let (directory, store, room) = try hall()
        defer { try? FileManager.default.removeItem(at: directory) }
        var next = room
        next.closets = nil
        var update = write(next, expected: room, variants: [])
        update.closetItems = ["closet-1": ["dressed": seen]]
        try store.updateRoom(update)
        #expect(try store.room().closets == nil)
    }

    // MARK: Decision 1081

    private func line(_ variant: String) -> HistoryEntry {
        HistoryEntry(timestamp: date, variant: variant, roomAnswer: .ceilingHeight(2.5), actor: .user)
    }

    @Test func anUnconfirmedLineIsCutUnderTheLockWithAFragmentAfterIt() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.append(line("first"))
        try store.append(line("ours"))
        let url = store.url.appendingPathComponent("history.jsonl")
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"half".utf8))
        try handle.close()
        #expect(store.removeUnconfirmedLine(line("ours")))
        #expect(try store.history() == [line("first")])
        #expect(try store.readHistory().droppedFragment == false)
    }

    @Test func aLineFollowedByAnotherWritersIsNotCut() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.append(line("ours"))
        try store.append(line("theirs"))
        #expect(!store.removeUnconfirmedLine(line("ours")))
        #expect(try store.history() == [line("ours"), line("theirs")])
        // A line that never reached the file leaves nothing to cut.
        #expect(store.removeUnconfirmedLine(line("never")))
    }
}
