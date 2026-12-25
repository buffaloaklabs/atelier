import Foundation
import Testing

@testable import AtelierCore

/// `ProjectStore.replaceRoom(with:expecting:recording:)`: a compare-and-swap of `room.json` for an answered gap, with
/// its history line (decision 352).
struct ProjectStoreReplaceRoomTests {
    private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// A package of `living-rect` with `door-1`'s swing cleared, and `good` saved as `main`.
    private func project() throws -> (directory: URL, store: ProjectStore, room: Room) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let catalog = try FixtureCatalog()
        var room = try catalog.room("living-rect").validated()
        room.openings[0].swing = nil
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living", room: room)
        try store.save(layout: catalog.layout(room: "living-rect", variant: "good"), variant: "main")
        return (directory, store, try store.room())
    }

    private func answerLine(_ answer: RoomAnswer) -> HistoryEntry {
        HistoryEntry(timestamp: date, variant: "main", roomAnswer: answer, actor: .user)
    }

    private func doorAnswer() -> RoomAnswer {
        .door(openingID: "door-1", kind: .door, swing: hinged)
    }

    @Test func replaceRoomWritesTheAnsweredRoom() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try store.manifest().modifiedAt
        let answered = try room.answering(doorAnswer())
        try store.replaceRoom(with: answered, expecting: room, recording: answerLine(doorAnswer()))
        #expect(try store.room() == answered.validated())
        #expect(try store.manifest().modifiedAt >= before)
    }

    @Test func replaceRoomRefusesARoomChangedOnDisk() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.setRoomType(.bedroom, expecting: .livingRoom)
        let file = store.url.appendingPathComponent("room.json")
        let onDisk = try Data(contentsOf: file)
        #expect(throws: ProjectStoreError.roomChanged) {
            try store.replaceRoom(
                with: try room.answering(doorAnswer()), expecting: room, recording: answerLine(doorAnswer()))
        }
        #expect(try Data(contentsOf: file) == onDisk)
        #expect(try store.history().isEmpty)
    }

    @Test func replaceRoomRefusesAnotherRoomsID() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        var answered = try room.answering(doorAnswer())
        answered.id = "other"
        #expect(throws: ProjectStoreError.roomIDChanged(expected: "living-rect", found: "other")) {
            try store.replaceRoom(with: answered, expecting: room, recording: answerLine(doorAnswer()))
        }
    }

    @Test func replaceRoomRefusesARoomThatBreaksALayout() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        var layout = try store.layout(variant: "main")
        let media = try #require(layout.zones.firstIndex { $0.id == "media" })
        layout.zones[media].focalPoint = .opening(id: "window-2")
        try store.save(layout: layout, variant: "window-view")
        var without = room
        without.openings.removeAll { $0.id == "window-2" }
        let file = store.url.appendingPathComponent("room.json")
        let onDisk = try Data(contentsOf: file)
        #expect {
            try store.replaceRoom(with: without, expecting: room, recording: answerLine(.ceilingHeight(2.44)))
        } throws: { error in
            if case ProjectStoreError.layoutInvalidated(let variant, _) = error {
                variant == "window-view"
            } else {
                false
            }
        }
        #expect(try Data(contentsOf: file) == onDisk)
    }

    /// A layout is named before anything is written, and nothing in it is moved or dropped (decision 1725).
    @Test func aFeatureALayoutFacesIsNotRemoved() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let shelves = FixedFeature(
            id: "shelving-1", kind: .shelving,
            footprint: OrientedBox(center: Vec2(x: 0.9, z: 2), width: 0.6, depth: 0.3, yawDegrees: 0), height: 2,
            blocksFloor: true)
        let adding = RoomAnswer.setFixedFeatures([shelves])
        let shelved = try room.answering(adding)
        try store.replaceRoom(with: shelved, expecting: room, recording: answerLine(adding))
        var layout = try store.layout(variant: "main")
        let media = try #require(layout.zones.firstIndex { $0.id == "media" })
        layout.zones[media].focalPoint = .feature(id: "shelving-1")
        try store.save(layout: layout, variant: "shelf-view")
        let file = store.url.appendingPathComponent("room.json")
        let onDisk = try Data(contentsOf: file)
        let removing = RoomAnswer.removeFixedFeatures(featureIDs: ["shelving-1"], sourceUIDs: [:])
        #expect {
            try store.replaceRoom(
                with: try shelved.answering(removing), expecting: shelved, recording: answerLine(removing))
        } throws: { error in
            if case ProjectStoreError.layoutInvalidated("shelf-view", _) = error { true } else { false }
        }
        #expect(try Data(contentsOf: file) == onDisk)
        #expect(try store.history().map(\.roomAnswer) == [adding])
    }

    /// A build that reads lines up to 19 refuses the line as a newer version's, and still opens the room (decision 1725).
    @Test func anOlderBuildRefusesTheLineAndOpensTheRoom() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        var column = FixedFeature(
            id: "column-1", kind: .column,
            footprint: OrientedBox(center: Vec2(x: 0.9, z: 2), width: 0.3, depth: 0.3, yawDegrees: 0), height: 2.4,
            blocksFloor: true)
        for answer in [
            RoomAnswer.setFixedFeatures([column]), .removeFixedFeatures(featureIDs: ["column-1"], sourceUIDs: [:]),
        ] {
            let line = answerLine(answer)
            let data = try ContractCoding.encoder.encode(line)
            #expect(throws: ProjectStoreError.newerSchemaVersion(file: "line", found: 20, supported: 19)) {
                _ = try store.decode(HistoryEntry.self, from: data, file: "line", supported: 19)
            }
        }
        column.kind = .baseCabinet
        let cabinet = try room.answering(.setFixedFeatures([column]))
        let data = try ContractCoding.encoder.encode(cabinet)
        #expect(try store.decode(Room.self, from: data, file: "room.json", supported: 11) == cabinet)
    }

    @Test func replaceRoomRefusesAnInvalidRoom() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        var broken = room
        broken.openings[1].offset = 10
        #expect {
            try store.replaceRoom(with: broken, expecting: room, recording: answerLine(.ceilingHeight(2.44)))
        } throws: { error in
            if case ProjectStoreError.invalid(let file, _) = error { file == "room.json" } else { false }
        }
    }

    /// Every variant that can be read is, not only the active one, and one that cannot is passed over (decision 1432).
    @Test func theStoreListsTheClosetIDsItsLayoutsIgnoresName() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect(try store.closetIDsNamedByIgnores() == [])
        func ignore(_ closetID: String?) -> IgnoredFinding {
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "doorApproachClear", key: "", itemIDs: [], openingIDs: ["door-1"], featureIDs: [],
                    closetID: closetID),
                ignoredAt: date)
        }
        var layout = try store.layout(variant: "main")
        layout.ignoredFindings = [ignore(nil)]
        try store.save(layout: layout, variant: "main")
        layout.ignoredFindings = [ignore(nil), ignore("closet-1")]
        try store.save(layout: layout, variant: "other")
        layout.ignoredFindings = [ignore("closet-2")]
        try store.save(layout: layout, variant: "broken")
        let broken = try #require(try store.manifest().variants.first { $0.name == "broken" })
        try Data("not a layout".utf8).write(to: store.url.appendingPathComponent(broken.file))
        #expect(try store.closetIDsNamedByIgnores() == ["closet-1"])
        try FileManager.default.removeItem(at: store.url.appendingPathComponent("project.json"))
        #expect(throws: ProjectStoreError.self) { try store.closetIDsNamedByIgnores() }
    }

    @Test func anAnswerLineRoundTrips() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let line = answerLine(doorAnswer())
        try store.replaceRoom(with: try room.answering(doorAnswer()), expecting: room, recording: line)
        #expect(try store.history() == [line])
        #expect(try store.history().first?.roomAnswer == doorAnswer())
        let data = try ContractCoding.encoder.encode(line)
        #expect(
            JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
            )
            .isEmpty)
    }

    @Test func anAnswerLineIsVersionFour() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let line = answerLine(doorAnswer())
        #expect(line.schemaVersion == 4)
        let data = try ContractCoding.encoder.encode(line)
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "line", found: 4, supported: 3)) {
            _ = try store.decode(HistoryEntry.self, from: data, file: "line", supported: 3)
        }
    }

    @Test func editAndRoomTypeLinesStillRead() throws {
        let edit =
            #"{"actor":"user","operation":{"itemID":"a","type":"lock"},"schemaVersion":1,"#
            + #""timestamp":"2026-09-21T00:00:00.000Z","variant":"main"}"#
        let type =
            #"{"actor":"user","roomType":{"from":"unspecified","to":"bedroom"},"schemaVersion":2,"#
            + #""timestamp":"2026-09-21T00:00:00.000Z","variant":"main"}"#
        let decodedEdit = try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(edit.utf8))
        #expect(decodedEdit.operation == .lock(itemID: "a"))
        let decodedType = try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(type.utf8))
        #expect(decodedType.roomTypeChange == RoomTypeChange(from: .unspecified, to: .bedroom))
        let both =
            #"{"actor":"user","roomAnswer":{"type":"ceilingHeight","height":2.5},"#
            + #""roomType":{"from":"unspecified","to":"bedroom"},"schemaVersion":4,"#
            + #""timestamp":"2026-09-21T00:00:00.000Z","variant":"main"}"#
        #expect(throws: DecodingError.self) {
            try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(both.utf8))
        }
    }

    @Test func aFailedAppendWritesTheRoomBack() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = ProjectStore(url: store.url, posix: failingWrites())
        #expect(throws: ProjectStoreError.self) {
            try failing.replaceRoom(
                with: try room.answering(doorAnswer()), expecting: room, recording: answerLine(doorAnswer()))
        }
        #expect(try store.room() == room)
        #expect(try store.history().isEmpty)
    }

    @Test func aFailedWriteBackIsUnconfirmed() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The append fails; the write back fails too, because room.json's folder no longer takes new files.
        let failing = ProjectStore(
            url: store.url,
            posix: POSIXCalls(
                write: { _, _, _ in
                    chmod(store.url.path, 0o555)
                    errno = EIO
                    return -1
                },
                pread: POSIXCalls.system.pread, fsync: POSIXCalls.system.fsync,
                ftruncate: POSIXCalls.system.ftruncate))
        defer { chmod(store.url.path, 0o755) }
        #expect {
            try failing.replaceRoom(
                with: try room.answering(doorAnswer()), expecting: room, recording: answerLine(doorAnswer()))
        } throws: { error in
            if case ProjectStoreError.unconfirmedSave = error { true } else { false }
        }
    }

    /// The room and its line are saved, so a manifest that then cannot take the new date is no failure (decision 1474).
    @Test func aManifestThatCannotBeDatedIsStillASave() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Once the history line is flushed, the package no longer takes new files.
        let failing = ProjectStore(
            url: store.url,
            posix: POSIXCalls(
                write: POSIXCalls.system.write, pread: POSIXCalls.system.pread,
                fsync: { descriptor in
                    let result = POSIXCalls.system.fsync(descriptor)
                    chmod(store.url.path, 0o555)
                    return result
                },
                ftruncate: POSIXCalls.system.ftruncate))
        defer { chmod(store.url.path, 0o755) }
        let before = try store.manifest()
        let answered = try room.answering(doorAnswer())
        try failing.replaceRoom(with: answered, expecting: room, recording: answerLine(doorAnswer()))
        #expect(try store.room() == answered.validated())
        #expect(try store.history() == [answerLine(doorAnswer())])
        #expect(try store.manifest() == before)
    }

    /// System calls whose history writes fail.
    private func failingWrites() -> POSIXCalls {
        POSIXCalls(
            write: { _, _, _ in
                errno = EIO
                return -1
            },
            pread: POSIXCalls.system.pread, fsync: POSIXCalls.system.fsync, ftruncate: POSIXCalls.system.ftruncate)
    }
}

extension ProjectStoreReplaceRoomTests {
    /// A finishes answer goes through the same compare-and-swap, at history version 5 (decision 763).
    @Test func replaceRoomWritesASurfacesAnswer() throws {
        let (directory, store, room) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let answer = RoomAnswer.surfaces(RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .lab)))
        let answered = try room.answering(answer)
        let line = HistoryEntry(timestamp: date, variant: "main", roomAnswer: answer, actor: .user)
        try store.replaceRoom(with: answered, expecting: room, recording: line)
        #expect(try store.room() == answered)
        #expect(try store.room().schemaVersion == 3)
        #expect(try store.history() == [line])
        #expect(try store.history().first?.schemaVersion == 5)
        #expect(throws: ProjectStoreError.roomChanged) {
            try store.replaceRoom(with: try room.answering(.surfaces(nil)), expecting: room, recording: line)
        }
    }
}
