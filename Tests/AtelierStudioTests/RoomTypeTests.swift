import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// The room's type in words, and its change as one undoable step of an edit session (decision 287), recorded in the
/// history (decision 290).
final class RoomTypeTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func store() throws -> ProjectStore {
        try house.store(forRoom: "living-rect")
    }

    private func open(_ variant: String = "good") throws -> EditSession {
        let store = try store()
        return try EditSession.open(store: store, variant: variant, room: try PreparedRoom(store.room()), profiles: [])
    }

    @Test func everyTypeHasItsWords() {
        #expect(RoomTypeText.name(.livingRoom) == "Living room")
        #expect(RoomTypeText.name(.bedroom) == "Bedroom")
        #expect(RoomTypeText.name(.homeOffice) == "Home office")
        #expect(RoomTypeText.name(.diningRoom) == "Dining room")
        #expect(RoomTypeText.name(.other) == "Other")
        #expect(RoomTypeText.name(.unspecified) == "Not set")
        #expect(Set(RoomTypeText.choices) == Set(RoomType.allCases))
        #expect(RoomTypeText.choices.count == RoomType.allCases.count)
    }

    @Test func changingTheTypeIsOneUndoableStepSavedToTheRoom() throws {
        var session = try open()
        #expect(session.room.room.roomType == .livingRoom)
        let historyBefore = try store().history()
        let outcome = try session.setRoomType(.bedroom)
        guard case .applied = outcome else {
            Issue.record("not applied: \(String(describing: outcome))")
            return
        }
        #expect(session.room.room.roomType == .bedroom)
        #expect(session.undoName == "Change Room Type")
        #expect(try store().room().roomType == .bedroom)
        // A new store reads it, as the app does after a relaunch.
        #expect(try ProjectStore(url: store().url).room().roomType == .bedroom)
        #expect(try house.store(forRoom: "living-rect").room().annotationGaps.isEmpty)
        // One history line, a room-type line naming the variant (decision 290).
        func newLines() throws -> [RoomTypeChange?] {
            try store().history().dropFirst(historyBefore.count).map(\.roomTypeChange)
        }
        #expect(try newLines() == [RoomTypeChange(from: .livingRoom, to: .bedroom)])
        #expect(try store().history().last?.variant == "good")
        #expect(try store().history().last?.actor == .user)

        #expect(try session.undo())
        #expect(session.room.room.roomType == .livingRoom)
        #expect(try store().room().roomType == .livingRoom)
        #expect(session.redoName == "Change Room Type")

        #expect(try session.redo())
        #expect(session.room.room.roomType == .bedroom)
        #expect(try store().room().roomType == .bedroom)
        #expect(!session.canRedo)
        // Undo and redo record what they changed, as a layout's undo does.
        #expect(
            try newLines() == [
                RoomTypeChange(from: .livingRoom, to: .bedroom), RoomTypeChange(from: .bedroom, to: .livingRoom),
                RoomTypeChange(from: .livingRoom, to: .bedroom),
            ])
    }

    @Test func aDroppedStepWritesNoLine() throws {
        var session = try open()
        _ = try session.setRoomType(.bedroom)
        try store().setRoomType(.other, expecting: .bedroom)
        let before = try store().history()
        #expect(try session.undo())
        #expect(session.droppedStepNotice == EditSession.staleUndoNotice)
        #expect(try store().history() == before)
    }

    @Test func aLineThatCannotBeRecordedPutsTheTypeBack() throws {
        let system = POSIXCalls.system
        let failing = ProjectStore(
            url: try store().url,
            posix: POSIXCalls(
                write: { _, _, _ in
                    errno = EIO
                    return -1
                }, pread: system.pread, fsync: system.fsync, ftruncate: system.ftruncate))
        let before = try store().history()
        var session = try EditSession.open(
            store: failing, variant: "good", room: try PreparedRoom(failing.room()), profiles: [])
        #expect(throws: EditSessionError.self) { _ = try session.setRoomType(.bedroom) }
        #expect(session.room.room.roomType == .livingRoom)
        #expect(!session.canUndo)
        #expect(try store().room().roomType == .livingRoom)
        #expect(try store().history() == before)
    }

    @Test func aRoomWithoutAStoreWritesNoLine() throws {
        let store = try store()
        let before = try store.history()
        var session = EditSession(
            layout: try store.layout(variant: "good"), variant: "good", room: try PreparedRoom(store.room()),
            profiles: [])
        _ = try session.setRoomType(.other)
        _ = try session.undo()
        #expect(try store.history() == before)
    }

    @Test func settingTheSameTypeChangesNothing() throws {
        var session = try open()
        #expect(try session.setRoomType(.livingRoom) == nil)
        #expect(!session.canUndo)
    }

    @Test func notSetIsAGapAgain() throws {
        var session = try open()
        _ = try session.setRoomType(.unspecified)
        #expect(try store().room().annotationGaps.contains(.roomTypeUnspecified))
    }

    @Test func undoRestoresTheTypeAcrossLayoutSteps() throws {
        var session = try open()
        let original = session.layout
        _ = try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
        _ = try session.setRoomType(.homeOffice)
        _ = try session.apply(.lock(itemID: "bookshelf-1"))
        while try session.undo() {}
        #expect(session.layout == original)
        #expect(session.room.room.roomType == .livingRoom)
        #expect(try store().room().roomType == .livingRoom)
        #expect(try store().layout(variant: "good") == original)
    }

    @Test func aTypeChangedOnDiskIsRefused() throws {
        var session = try open()
        try store().setRoomType(.diningRoom, expecting: .livingRoom)
        #expect(throws: EditSessionError.store(.roomTypeChanged(expected: "livingRoom", found: "diningRoom"))) {
            _ = try session.setRoomType(.bedroom)
        }
        #expect(session.room.room.roomType == .livingRoom)
        #expect(!session.canUndo)
        #expect(try store().room().roomType == .diningRoom)
    }

    @Test func anotherSessionAdoptsTheType() throws {
        var first = try open("good")
        var second = try open("no-lamps")
        _ = try first.setRoomType(.bedroom)
        second.adoptRoomType(.bedroom)
        #expect(second.room.room.roomType == .bedroom)
        #expect(!second.canUndo)
        // The second session's next layout edit saves over the room as it now stands.
        _ = try second.apply(.lock(itemID: "sofa-1"))
        #expect(try store().room().roomType == .bedroom)
    }

    @Test func undoAndRedoNeverOverwriteALaterChangeFromAnotherSession() throws {
        var good = try open("good")
        var noLamps = try open("no-lamps")
        _ = try good.apply(.lock(itemID: "sofa-1"))
        _ = try good.setRoomType(.bedroom)
        noLamps.adoptRoomType(.bedroom)
        _ = try noLamps.setRoomType(.homeOffice)
        good.adoptRoomType(.homeOffice)

        // Undo in `good` would write living room over the office: the step is dropped, writing nothing.
        #expect(try good.undo())
        #expect(good.droppedStepNotice == EditSession.staleUndoNotice)
        #expect(try store().room().roomType == .homeOffice)
        #expect(good.room.room.roomType == .homeOffice)
        #expect(!good.canRedo)
        // The layout step beneath is still reachable.
        #expect(good.undoName == "Lock sofa-1")
        #expect(try good.undo())
        #expect(good.droppedStepNotice == nil)
        #expect(try store().layout(variant: "good").item("sofa-1")?.locked != true)

        // Redo is a compare-and-swap too: `no-lamps` undoes to bedroom, then `good` changes it, and the redo of the
        // office is dropped.
        #expect(try noLamps.undo())
        #expect(try store().room().roomType == .bedroom)
        good.adoptRoomType(.bedroom)
        _ = try good.setRoomType(.diningRoom)
        #expect(try noLamps.redo())
        #expect(noLamps.droppedStepNotice == EditSession.staleRedoNotice)
        #expect(noLamps.room.room.roomType == .diningRoom)
        #expect(try store().room().roomType == .diningRoom)
        #expect(!noLamps.canRedo && !noLamps.canUndo)
    }

    // MARK: The room's step in every session (decision 291)

    /// The session's room-type event, which must be there.
    private func taken(_ session: inout EditSession) throws -> RoomTypeEvent {
        let event = session.takeRoomTypeEvent()
        return try #require(event)
    }

    @Test func anotherSessionThatAdoptsTheChangeCanUndoIt() throws {
        var good = try open("good")
        var noLamps = try open("no-lamps")
        _ = try noLamps.apply(.lock(itemID: "sofa-1"))
        _ = try good.setRoomType(.bedroom)
        let changed = try taken(&good)
        #expect(good.takeRoomTypeEvent() == nil)
        noLamps.adopt(changed)
        #expect(noLamps.room.room.roomType == .bedroom)
        // The change is the newest step in `no-lamps` too, above its own lock.
        #expect(noLamps.undoName == "Change Room Type")
        #expect(noLamps.roomTypeSteps.count == 1)

        #expect(try noLamps.undo())
        #expect(noLamps.droppedStepNotice == nil)
        #expect(try store().room().roomType == .livingRoom)
        #expect(noLamps.redoName == "Change Room Type")
        let undone = try taken(&noLamps)
        good.adopt(undone)
        #expect(good.room.room.roomType == .livingRoom)
        #expect(!good.canUndo)
        // The lock beneath is still `no-lamps`' to undo.
        #expect(noLamps.undoName == "Lock sofa-1")

        // Only the session that undid it redoes it; the others take the step back.
        #expect(try noLamps.redo())
        #expect(try store().room().roomType == .bedroom)
        good.adopt(try taken(&noLamps))
        #expect(good.room.room.roomType == .bedroom)
        #expect(good.undoName == "Change Room Type")
    }

    @Test func undoFollowsTheOrderTheChangesWereMadeAcrossSessions() throws {
        var good = try open("good")
        var noLamps = try open("no-lamps")
        _ = try good.setRoomType(.bedroom)
        noLamps.adopt(try taken(&good))
        _ = try noLamps.setRoomType(.homeOffice)
        good.adopt(try taken(&noLamps))

        // Undo in `good` undoes the later change first, made in `no-lamps`, then its own.
        #expect(try good.undo())
        #expect(good.droppedStepNotice == nil)
        #expect(try store().room().roomType == .bedroom)
        noLamps.adopt(try taken(&good))
        #expect(noLamps.room.room.roomType == .bedroom)
        #expect(noLamps.roomTypeSteps.count == 1)
        #expect(try good.undo())
        #expect(try store().room().roomType == .livingRoom)
        noLamps.adopt(try taken(&good))
        #expect(!noLamps.canUndo && !good.canUndo)
    }

    @Test func aNewChangeSupersedesAnUndoneOneElsewhere() throws {
        var good = try open("good")
        var noLamps = try open("no-lamps")
        _ = try good.setRoomType(.bedroom)
        noLamps.adopt(try taken(&good))
        _ = try good.undo()
        noLamps.adopt(try taken(&good))
        _ = try noLamps.setRoomType(.diningRoom)
        good.adopt(try taken(&noLamps))
        // `good`'s redo of the bedroom is gone: a later change took its place.
        #expect(!good.canRedo)
        #expect(good.undoName == "Change Room Type")
    }

    @Test func aDroppedStepLeavesEverySession() throws {
        var good = try open("good")
        var noLamps = try open("no-lamps")
        _ = try good.setRoomType(.bedroom)
        noLamps.adopt(try taken(&good))
        try store().setRoomType(.other, expecting: .bedroom)
        #expect(try good.undo())
        #expect(good.droppedStepNotice == EditSession.staleUndoNotice)
        noLamps.adopt(try taken(&good))
        #expect(noLamps.room.room.roomType == .other)
        #expect(!noLamps.canUndo)
    }

    @Test func aSessionOpenedLaterTakesTheRoomsSteps() throws {
        var good = try open("good")
        _ = try good.setRoomType(.bedroom)
        _ = try good.apply(.lock(itemID: "sofa-1"))
        var later = try open("no-lamps")
        later.seedRoomTypeSteps(good.roomTypeSteps)
        #expect(later.undoName == "Change Room Type")
        #expect(try later.undo())
        #expect(try store().room().roomType == .livingRoom)
        // A session with steps of its own is not seeded.
        var busy = try open("walkway-20-inches")
        _ = try busy.apply(.lock(itemID: "sofa-1"))
        busy.seedRoomTypeSteps(good.roomTypeSteps)
        #expect(busy.undoName == "Lock sofa-1")
    }

    @Test func aTypeChangedOnDiskMakesItsUndoStale() throws {
        var session = try open()
        _ = try session.setRoomType(.bedroom)
        try store().setRoomType(.other, expecting: .bedroom)
        #expect(try session.undo())
        #expect(session.droppedStepNotice == EditSession.staleUndoNotice)
        #expect(session.room.room.roomType == .other)
        #expect(try store().room().roomType == .other)
    }

    @Test func aRoomWithoutAStoreChangesInMemory() throws {
        let store = try store()
        var session = EditSession(
            layout: try store.layout(variant: "good"), variant: "good", room: try PreparedRoom(store.room()),
            profiles: [])
        _ = try session.setRoomType(.other)
        #expect(session.room.room.roomType == .other)
        #expect(try store.room().roomType == .livingRoom)
    }
}
