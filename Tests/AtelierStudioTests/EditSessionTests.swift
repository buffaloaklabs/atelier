import Foundation
import Synchronization
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// Each test edits `living-rect`'s `good` variant in a fresh fixture house, with no profile.
final class EditSessionTests {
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

    private func variantFile() throws -> URL {
        try store().url.appending(path: "designs/good.json")
    }

    private func openGood() throws -> EditSession {
        let store = try store()
        return try EditSession.open(store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
    }

    private func requireApplied(_ outcome: EditOutcome) throws -> ReportDelta {
        guard case .applied(let delta) = outcome else {
            Issue.record("not applied: \(outcome)")
            throw Failure.notApplied
        }
        return delta
    }

    private enum Failure: Error { case notApplied }

    /// A step kept from the designer conversation takes the yaws its proposal showed, the item's own, while a person's
    /// turn keeps the yaw asked (decisions 1202 and 1398).
    @Test func aRequestedTurnTakesTheItemsOwnYaws() throws {
        let sofa = try #require(try openGood().layout.item("sofa-1"))
        let turn = EditOperation.rotate(itemID: "sofa-1", yawDegrees: sofa.yawDegrees + 15)
        var requested = try openGood()
        guard case .refused = try requested.apply(turn, request: EditRequestRecord(words: "Turn it", requested: turn))
        else {
            Issue.record("A requested turn 15° off the room's directions was not refused")
            return
        }
        #expect(requested.layout.item("sofa-1")?.yawDegrees == sofa.yawDegrees)
        var own = try openGood()
        _ = try requireApplied(try own.apply(turn))
        #expect(own.layout.item("sofa-1")?.yawDegrees == Angle.normalized(sofa.yawDegrees + 15))
    }

    /// A step from the designer conversation records the owner's request on each of its lines (decision 1202).
    @Test func aStepsLinesAllCarryItsRequest() throws {
        var session = try openGood()
        let original = session.layout
        let operations = GroupMove.operations(
            moving: ["sofa-1", "armchair-1"], by: Vec2(x: -0.1, z: -0.2), in: original, room: session.room.room,
            tolerance: RuleConstants.standard.restingTolerance)
        #expect(operations.count == 2)
        let request = EditRequestRecord(
            words: "Pull the sofa and the armchair\naway from the wall",
            requested: .tryAlternative(scope: .zone(id: "media")))
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try requireApplied(try session.apply(operations, named: "Move 2 items", at: date, request: request))
        let history = try store().history()
        #expect(history.count == 2)
        #expect(history.compactMap(\.operation) == operations)
        #expect(history.allSatisfy { $0.request == request })
        #expect(history.allSatisfy { $0.schemaVersion == HistoryEntry.conversationSchemaVersion })
        #expect(Set(history.map(\.timestamp)).count == 1)
        #expect(request.words == "Pull the sofa and the armchair away from the wall")

        // One operation with a request goes through the single-operation path and carries it too.
        let plant = try #require(session.layout.item("plant-1"))
        _ = try requireApplied(
            try session.apply(
                .move(itemID: "plant-1", position: plant.position + Vec2(x: 0.05, z: 0)), at: date, request: request))
        #expect(try store().history().last?.request == request)
        #expect(session.undoName == "Move plant-1")
        // Named, a step of one operation keeps the name its request gave it (decision 1214).
        _ = try requireApplied(
            try session.apply([.remove(itemID: "plant-1")], named: "Swap plant-1", at: date, request: request))
        #expect(session.undoName == "Swap plant-1")
        #expect(try store().history().last?.request == request)
        #expect(try session.undo())
        // Without one, a line is written as before.
        _ = try requireApplied(try session.apply(.lock(itemID: "plant-1"), at: date))
        let last = try #require(try store().history().last)
        #expect(last.request == nil && last.schemaVersion == HistoryEntry.editSchemaVersion)
        #expect(EditSession.stepName(.setZonePurpose(zoneID: "zone-1", purpose: .reading)) == "Set zone-1 to Reading")
        #expect(EditSession.stepName(.stand(itemID: "basket-1", on: "dresser-1")) == "Stand basket-1 on dresser-1")
        #expect(EditSession.stepName(.stand(itemID: "basket-1", on: nil)) == "Stand basket-1 on the Floor")
    }

    /// The playbook read again: the layout is rescored under the profile it names as that now is, and undo and redo go
    /// on as they were (decision 1250).
    @Test func newProfilesRescoreTheLayoutAndKeepItsSteps() throws {
        func learned(_ measure: TendencyMeasure) -> DesignProfile {
            .learnedOnly([Tendency(measure: measure, minimum: 0.01, maximum: nil)])
        }
        let store = try store()
        var session = try EditSession.open(
            store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [learned(.floated)])
        let plain = session.report
        _ = try requireApplied(try session.apply(.setProfile(profileID: DesignProfile.learnedOnlyID)))
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.35, z: 0.75))))
        try #require(try session.undo())
        let (layout, history) = (session.layout, try store.history().count)
        #expect(session.report.deferrals?.contains { $0.ruleID == "balance" } != true)

        session.adoptProfiles([learned(.symmetry)])
        #expect(try store.history().count == history)
        #expect(session.layout == layout)
        #expect(session.profile == learned(.symmetry))
        #expect(session.report.deferrals?.contains { $0.ruleID == "balance" } == true)
        #expect(session.canUndo && session.canRedo)
        #expect(try session.redo())
        #expect(session.profile == learned(.symmetry))

        // With its profile gone the layout is judged as none, and an undo past the style is as before.
        session.adoptProfiles([])
        #expect(session.profile == nil && session.report.profileID == nil)
        #expect(try session.undo())
        #expect(try session.undo())
        #expect(session.report == plain)
    }

    @Test func severalMovesAreOneStep() throws {
        var session = try openGood()
        let original = session.layout
        let offset = Vec2(x: -0.1, z: -0.2)
        let operations = GroupMove.operations(
            moving: ["sofa-1", "armchair-1"], by: offset, in: original, room: session.room.room,
            tolerance: RuleConstants.standard.restingTolerance)
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try requireApplied(try session.apply(operations, named: "Move 2 items", at: date))
        #expect(session.undoName == "Move 2 items")
        let history = try store().history()
        #expect(history.compactMap(\.operation) == operations)
        #expect(Set(history.map(\.timestamp)).count == 1)
        for id in ["sofa-1", "armchair-1"] {
            let before = try #require(original.item(id)).position
            #expect((try #require(session.layout.item(id)).position - (before + offset)).length < 1e-9)
        }
        #expect(try session.undo())
        #expect(session.layout == original)
        #expect(session.undoName == nil)
    }

    @Test func aRefusedMoveRefusesTheWholeGroup() throws {
        var session = try openGood()
        let original = session.layout
        let operations: [EditOperation] = [
            .move(itemID: "sofa-1", position: Vec2(x: 1.7, z: 4.3)),
            .move(itemID: "armchair-1", position: Vec2(x: -5, z: -5)),
        ]
        guard case .refused(let refusal) = try session.apply(operations, named: "Move 2 items") else {
            Issue.record("not refused")
            return
        }
        #expect(refusal.reason == .outsideRoom)
        #expect(session.layout == original)
        #expect(try store().history().isEmpty)
        #expect(session.undoName == nil)
    }

    @Test func undoReturnsTheExactLayout() throws {
        var session = try openGood()
        let original = session.layout
        let steps: [EditOperation] = [
            .move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)),
            .rotate(itemID: "reading-chair-1", yawDegrees: 180),
            .move(itemID: "side-table-1", position: Vec2(x: 3.2, z: 4.3)),  // carries table-lamp-1
            .resize(itemID: "sofa-1", size: ItemSize(width: 2.0, depth: 0.9, height: 0.8)),
            .lock(itemID: "bookshelf-1"),
            .remove(itemID: "plant-1"),
        ]
        for step in steps { _ = try requireApplied(try session.apply(step)) }
        #expect(session.undoName == "Remove plant-1")
        while try session.undo() {}
        #expect(session.layout == original)
        #expect(try store().layout(variant: "good") == original)
        #expect(session.report == RuleCatalog.standard.evaluate(prepared: session.room, layout: original))
        #expect(!session.canUndo && session.undoName == nil)
        #expect(session.redoName == "Move armchair-1")
    }

    @Test func redoReappliesAndANewEditClearsRedo() throws {
        var session = try openGood()
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))))
        _ = try requireApplied(try session.apply(.lock(itemID: "bookshelf-1")))
        let afterTwo = session.layout
        #expect(try session.undo())
        #expect(session.canRedo && session.redoName == "Lock bookshelf-1")
        #expect(try session.redo())
        #expect(session.layout == afterTwo)
        #expect(try store().layout(variant: "good") == afterTwo)
        #expect(!session.canRedo)
        #expect(try !session.redo())
        #expect(try session.undo())
        _ = try requireApplied(try session.apply(.rotate(itemID: "reading-chair-1", yawDegrees: 180)))
        #expect(!session.canRedo && session.redoName == nil)
    }

    @Test func everyCommitAppendsHistory() throws {
        var session = try openGood()
        let original = try #require(session.layout.item("armchair-1")).position
        let moved = Vec2(x: 3.0, z: 2.6)
        let date = Date(timeIntervalSince1970: 1_790_000_000.125)
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: moved), at: date))
        #expect(
            try store().history() == [
                HistoryEntry(
                    timestamp: date, variant: "good", operation: .move(itemID: "armchair-1", position: moved),
                    actor: .user)
            ])
        #expect(try session.undo(at: date))
        let history = try store().history()
        #expect(history.count == 2)
        #expect(history.last?.operation == .move(itemID: "armchair-1", position: original))
        #expect(history.last?.actor == .user && history.last?.variant == "good")
    }

    @Test func aRefusedEditChangesNothingOnDisk() throws {
        var session = try openGood()
        let before = try Data(contentsOf: variantFile())
        let outcome = try session.apply(.move(itemID: "sofa-1", position: Vec2(x: -9, z: -9)))
        guard case .refused(let refusal) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(refusal.reason == .outsideRoom)
        #expect(try Data(contentsOf: variantFile()) == before)
        #expect(try store().history().isEmpty)
        #expect(!session.canUndo)
    }

    @Test func anEditThatDoesNotValidateIsRefusedWithItsIssues() throws {
        var session = try openGood()
        let before = try Data(contentsOf: variantFile())
        let outcome = try session.apply(.remove(itemID: "tv-stand-1"))  // takes tv-1, the media zone's focal point
        guard case .invalid(let issues) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(issues.contains { $0.path.hasPrefix("/zones/") })
        #expect(session.layout.item("tv-stand-1") != nil)
        #expect(try Data(contentsOf: variantFile()) == before)
        #expect(!session.canUndo)
    }

    @Test func aCommitRefusesALayoutChangedOnDisk() throws {
        var session = try openGood()
        let original = session.layout
        var other = session.layout
        other.items.removeAll { $0.id == "plant-1" }
        try store().save(layout: other, variant: "good")
        #expect(throws: EditSessionError.changedOnDisk(variant: "good")) {
            try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
        }
        #expect(try store().layout(variant: "good") == other)
        #expect(session.layout == original && !session.canUndo)
        #expect(try store().history().isEmpty)
    }

    /// Two sessions on one variant: the second to commit finds the first's save, and the store's refusal reaches it as
    /// `changedOnDisk` (decision 750).
    @Test func editSessionMapsLayoutChangedToChangedOnDisk() throws {
        var first = try openGood()
        var second = try openGood()
        _ = try requireApplied(try first.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))))
        let saved = try store().layout(variant: "good")
        #expect(throws: EditSessionError.changedOnDisk(variant: "good")) {
            try second.apply(.remove(itemID: "plant-1"))
        }
        #expect(try store().layout(variant: "good") == saved)
        #expect(try store().history().count == 1)
    }

    /// Refuses the first write of the manifest, as a full disk that is then cleared would.
    private final class ManifestRefusedOnce: FileCoordinating {
        private let refused = Mutex(false)

        func coordinateWriting(at url: URL, _ accessor: (URL) throws -> Void) throws {
            let refuses = refused.withLock { refused in
                guard !refused, url.lastPathComponent == "project.json" else { return false }
                refused = true
                return true
            }
            if refuses { throw CocoaError(.fileWriteOutOfSpace) }
            try accessor(url)
        }
    }

    /// The layout is saved, so a manifest that then cannot take the new date is no failure, and the session is not left
    /// behind its file (decision 1566).
    @Test func anEditWhoseManifestCannotBeDatedIsStillASave() throws {
        let store = ProjectStore(url: try store().url, coordinator: ManifestRefusedOnce())
        var session = try EditSession.open(
            store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))))
        #expect(try store.layout(variant: "good") == session.layout)
        _ = try requireApplied(try session.apply(.remove(itemID: "plant-1")))
        #expect(try store.layout(variant: "good") == session.layout)
        #expect(try store.history().count == 2)
    }

    /// A history that cannot be appended puts the earlier layout back and leaves the session as it was.
    @Test func aFailedHistoryAppendLeavesTheFileAndSessionAsTheyWere() throws {
        let good = try store()
        let system = POSIXCalls.system
        let failing = ProjectStore(
            url: good.url,
            posix: POSIXCalls(
                write: { system.write($0, $1, $2) },
                pread: { system.pread($0, $1, $2, $3) },
                fsync: { _ in
                    errno = EIO
                    return -1
                },
                ftruncate: { system.ftruncate($0, $1) }))
        var session = try EditSession.open(
            store: failing, variant: "good", room: try PreparedRoom(good.room()), profiles: [])
        let original = session.layout
        let before = try Data(contentsOf: variantFile())
        #expect(throws: EditSessionError.self) {
            try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
        }
        #expect(session.layout == original && !session.canUndo)
        #expect(try good.layout(variant: "good") == original)
        #expect(try Data(contentsOf: variantFile()) == before)
        #expect(try good.history().isEmpty)
    }

    /// A step of several operations is recorded whole or not at all: a write that stops after the first line leaves
    /// no line of the step in the history (decision 625).
    @Test func aGroupStepWhoseHistoryFailsPartWayRecordsNothing() throws {
        let good = try store()
        let system = POSIXCalls.system
        let calls = WriteCount()
        let failing = ProjectStore(
            url: good.url,
            posix: POSIXCalls(
                write: { descriptor, bytes, count in
                    // The first call writes through the first line's newline; every later one fails.
                    guard calls.next() == 0, let bytes else {
                        errno = EIO
                        return -1
                    }
                    let buffer = UnsafeRawBufferPointer(start: bytes, count: count)
                    let end = (buffer.firstIndex(of: UInt8(ascii: "\n")) ?? (count - 1)) + 1
                    return system.write(descriptor, bytes, end)
                },
                pread: { system.pread($0, $1, $2, $3) },
                fsync: { system.fsync($0) },
                ftruncate: { system.ftruncate($0, $1) }))
        var session = try EditSession.open(
            store: failing, variant: "good", room: try PreparedRoom(good.room()), profiles: [])
        let original = session.layout
        let operations = GroupMove.operations(
            moving: ["sofa-1", "armchair-1"], by: Vec2(x: -0.1, z: -0.2), in: original, room: session.room.room,
            tolerance: RuleConstants.standard.restingTolerance)
        #expect(throws: EditSessionError.self) {
            try session.apply(operations, named: "Move 2 items")
        }
        #expect(session.layout == original && !session.canUndo)
        #expect(try good.layout(variant: "good") == original)
        #expect(try good.history().isEmpty)
    }

    /// When the earlier layout cannot be put back either, the edit is on disk and the error says so.
    @Test func aFailedRollbackIsReportedAsAnUnconfirmedSave() throws {
        let good = try store()
        let designs = good.url.appending(path: "designs")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: designs.path) }
        let system = POSIXCalls.system
        let failing = ProjectStore(
            url: good.url,
            posix: POSIXCalls(
                write: { system.write($0, $1, $2) },
                pread: { system.pread($0, $1, $2, $3) },
                fsync: { _ in
                    // The history's flush fails, and `designs/` can no longer take the rollback's temporary file.
                    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: designs.path)
                    errno = EIO
                    return -1
                },
                ftruncate: { system.ftruncate($0, $1) }))
        var session = try EditSession.open(
            store: failing, variant: "good", room: try PreparedRoom(good.room()), profiles: [])
        let original = session.layout
        #expect {
            try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
        } throws: { error in
            guard case EditSessionError.unconfirmedSave = error else { return false }
            return true
        }
        #expect(session.layout == original && !session.canUndo)
        #expect(try good.layout(variant: "good").item("armchair-1")?.position == Vec2(x: 3.0, z: 2.6))
    }

    @Test func anInvalidResultIsKeptAndMarkedInvalid() throws {
        var session = try openGood()
        // Where the fixture `chair-in-door-swing` puts it, in door-1's swing.
        let delta = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.84, z: 1.2))))
        #expect(delta.validBefore && !delta.validAfter)
        #expect(delta.findings.first?.change == .newHardFailure)
        #expect(!session.report.isValid)
        #expect(try store().layout(variant: "good") == session.layout)
    }

    /// The store keeps dates to the millisecond; a layout made now carries more, and the next commit must still match
    /// the file.
    @Test func aCommitAfterReplacingWithAFinerDateStillMatchesTheFile() throws {
        var session = try openGood()
        var replacement = session.layout
        replacement.provenance = LayoutProvenance(
            path: .intent, createdAt: Date(timeIntervalSince1970: 1_790_000_000.0004))
        for index in replacement.items.indices where replacement.items[index].id == "plant-1" {
            replacement.items[index].position = Vec2(x: 3.9, z: 0.4)
        }
        _ = try requireApplied(try session.replace(with: replacement, named: "Solve", actor: .solver))
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))))
        #expect(try store().layout(variant: "good") == session.layout)
    }

    /// A change kept in the headset is a whole layout, and its lines carry the owner's words too (decision 2109).
    @Test func aReplacedLayoutsLinesCarryItsRequest() throws {
        var session = try openGood()
        var next = session.layout
        let index = try #require(next.items.firstIndex { $0.id == "plant-1" })
        next.items[index].position.x += 0.05
        let request = EditRequestRecord(
            words: "a little to the right", requested: .move(itemID: "plant-1", position: next.items[index].position))
        _ = try requireApplied(
            try session.replace(with: next, named: "Made-up Step", actor: .user, request: request))
        #expect(try store().history().map(\.request) == [request])
    }

    @Test func replaceRecordsTheDiff() throws {
        var session = try openGood()
        let original = session.layout
        var replacement = original
        for index in replacement.items.indices where replacement.items[index].id == "armchair-1" {
            replacement.items[index].position = Vec2(x: 3.0, z: 2.6)
        }
        for index in replacement.items.indices where replacement.items[index].id == "plant-1" {
            replacement.items[index].position = Vec2(x: 3.9, z: 0.4)
        }
        _ = try requireApplied(try session.replace(with: replacement, named: "Repair", actor: .solver))
        #expect(session.layout == replacement && session.undoName == "Repair")
        let history = try store().history()
        #expect(
            history.map(\.operation) == [
                .move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)),
                .move(itemID: "plant-1", position: Vec2(x: 3.9, z: 0.4)),
            ])
        #expect(history.allSatisfy { $0.actor == .solver })
        #expect(try session.undo())
        #expect(session.layout == original)
        #expect(try store().layout(variant: "good") == original)
    }

    @Test func theUndoStackKeepsTwoHundredSteps() {
        #expect(EditSession.maximumUndoSteps == 200)
    }

    /// With a smaller limit, so the test makes a few evaluations rather than four hundred.
    @Test func theOldestUndoStepIsDropped() throws {
        let store = try store()
        var session = EditSession(
            layout: try store.layout(variant: "good"), variant: "good", room: try PreparedRoom(store.room()),
            profiles: [])
        session.undoLimit = 3
        for yaw in [180.0, 90, 180, 90] {
            _ = try requireApplied(try session.apply(.rotate(itemID: "reading-chair-1", yawDegrees: yaw)))
        }
        var undone = 0
        while try session.undo() { undone += 1 }
        #expect(undone == 3)
        #expect(session.layout.item("reading-chair-1")?.yawDegrees == 180)
        // A session without a store writes nothing.
        #expect(try store.history().isEmpty)
    }

    // MARK: Changing the style (decision 285)

    private static let shippedProfiles: [DesignProfile] =
        (try? Playbook.load(from: repoRoot.appending(path: "Playbook")).profiles) ?? []

    private func openGoodWithProfiles() throws -> EditSession {
        let store = try store()
        return try EditSession.open(
            store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: Self.shippedProfiles)
    }

    @Test func aChangeOfStyleRescoresUnderTheNewProfile() throws {
        var session = try openGoodWithProfiles()
        #expect(session.profile == nil && session.report.profileID == nil)
        let classical = try #require(Self.shippedProfiles.first { $0.id == "classical-symmetry" })
        _ = try requireApplied(try session.apply(.setProfile(profileID: "classical-symmetry")))
        #expect(session.layout.provenance.profileID == "classical-symmetry")
        #expect(session.profile == classical)
        #expect(
            session.report
                == RuleCatalog.standard.evaluate(
                    prepared: session.room, layout: session.layout, mode: .full, profile: classical))
        #expect(session.report.profileID == "classical-symmetry")
        #expect(session.undoName == "Change Style")
        #expect(try store().layout(variant: "good").provenance.profileID == "classical-symmetry")
        let line = try #require(try store().history().last)
        #expect(line.operation == .setProfile(profileID: "classical-symmetry") && line.actor == .user)
    }

    @Test func undoAndRedoRestoreTheStyleAndItsScore() throws {
        var session = try openGoodWithProfiles()
        let plain = session.report
        _ = try requireApplied(try session.apply(.setProfile(profileID: "japandi")))
        let styled = session.report
        #expect(try session.undo())
        #expect(session.profile == nil && session.layout.provenance.profileID == nil)
        #expect(session.report == plain)
        #expect(try store().history().last?.operation == .setProfile(profileID: nil))
        #expect(session.redoName == "Change Style")
        #expect(try session.redo())
        #expect(session.profile?.id == "japandi")
        #expect(session.report == styled)
        #expect(try store().history().last?.operation == .setProfile(profileID: "japandi"))
    }

    /// A style the profiles given do not hold is kept on the layout and judged as none, as the studio judges a layout
    /// naming a profile the playbook lacks.
    @Test func anUnknownStyleIsJudgedAsNone() throws {
        var session = try openGoodWithProfiles()
        let plain = session.report
        _ = try requireApplied(try session.apply(.setProfile(profileID: "made-up-style")))
        #expect(session.layout.provenance.profileID == "made-up-style")
        #expect(session.profile == nil)
        #expect(session.report == plain)
    }

    @Test func aSessionOpensUnderTheProfileItsLayoutNames() throws {
        let store = try store()
        let session = try EditSession.open(
            store: store, variant: "style-japandi", room: try PreparedRoom(store.room()),
            profiles: Self.shippedProfiles)
        #expect(session.profile?.id == "japandi")
        #expect(session.report.profileID == "japandi")
    }

    /// Choosing a piece is one undoable step, recorded as one `setPiece` line at version 3 (decision 306).
    @Test func choosingAPieceIsOneUndoableStep() throws {
        var session = try openGood()
        let original = session.layout
        let harbor = PieceAssignment(
            pieceID: "harbor-sofa", kind: .sofa, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))
        _ = try requireApplied(try session.apply(.setPiece(itemID: "sofa-1", piece: harbor)))
        #expect(session.undoName == "Choose Piece for sofa-1")
        #expect(session.layout.item("sofa-1")?.pieceID == "harbor-sofa")
        let history = try store().history()
        #expect(history.map(\.operation) == [.setPiece(itemID: "sofa-1", piece: harbor)])
        #expect(history.map(\.schemaVersion) == [HistoryEntry.pieceSchemaVersion])
        #expect(try session.undo())
        #expect(session.layout == original)
        #expect(try store().layout(variant: "good") == original)
        #expect(
            try store().history().suffix(2).map(\.operation) == [
                .setPiece(itemID: "sofa-1", piece: nil),
                .resize(itemID: "sofa-1", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85)),
            ])
        #expect(try session.redo())
        _ = try requireApplied(try session.apply(.setPiece(itemID: "sofa-1", piece: nil)))
        #expect(session.undoName == "Clear Piece from sofa-1")
    }

    // MARK: A room that changed by an answer (decision 363)

    @Test func adoptingARoomRescoresTheLayout() throws {
        let store = try store()
        var room = try store.room()
        room.openings[0].swing = nil
        var session = EditSession(
            layout: try store.layout(variant: "good"), variant: "good", room: try PreparedRoom(room), profiles: [])
        let before = session.report
        let layout = session.layout
        var swung = room
        swung.openings[0].swing = DoorSwing(style: .hinged, hinge: .nearEnd, direction: .inward)
        let next = try PreparedRoom(swung.validated())
        try session.adoptRoom(next)
        #expect(session.room.room == next.room)
        #expect(session.layout == layout)
        #expect(session.report == RuleCatalog.standard.evaluate(prepared: next, layout: layout, mode: .full))
        #expect(session.report != before)
        #expect(!session.canUndo)
    }

    @Test func adoptingARoomTheLayoutDoesNotFitThrows() throws {
        let store = try store()
        var layout = try store.layout(variant: "good")
        let media = try #require(layout.zones.firstIndex { $0.id == "media" })
        layout.zones[media].focalPoint = .opening(id: "window-2")
        var session = EditSession(
            layout: layout, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
        let report = session.report
        var without = try store.room()
        without.openings.removeAll { $0.id == "window-2" }
        #expect(throws: EditSessionError.self) { try session.adoptRoom(try PreparedRoom(without.validated())) }
        #expect(session.report == report)
        #expect(session.room.room.opening("window-2") != nil)
    }

    /// Writes whether `door-1` has glass, as an answer does, and returns the room as stored.
    private func writeGlass(_ glazed: Bool) throws -> PreparedRoom {
        let store = try store()
        let room = try store.room()
        let answer = RoomAnswer.glazed(openingID: "door-1", glazed: glazed)
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
        return try PreparedRoom(try store.room())
    }

    private let doorCovering = [
        OpeningCovering(
            openingID: "door-1", covering: WindowCovering(type: .roller, mount: .outside, source: .lab))
    ]

    /// A step whose layout the room no longer allows is dropped, with a notice, so the steps beneath stay reachable
    /// (decision 1562).
    @Test func anUndoTheRoomNoLongerAllowsIsDropped() throws {
        _ = try writeGlass(true)
        var session = try openGood()
        let original = try #require(session.layout.item("armchair-1")).position
        _ = try requireApplied(try session.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))))
        _ = try requireApplied(try session.apply(.setCoverings(doorCovering)))
        _ = try requireApplied(try session.apply(.setCoverings(nil)))
        try session.adoptRoom(try writeGlass(false))
        let layout = session.layout
        let lines = try store().history().count
        #expect(try session.undo())
        #expect(session.droppedStepNotice != nil)
        #expect(session.layout == layout)
        #expect(!session.canRedo)
        #expect(try store().history().count == lines)
        // The step that made the proposal would change nothing now, so it went too.
        #expect(session.undoName == "Move armchair-1")
        #expect(try session.undo())
        #expect(session.droppedStepNotice == nil)
        #expect(session.layout.item("armchair-1")?.position == original)
        #expect(try store().layout(variant: "good") == session.layout)
    }

    @Test func aRedoTheRoomNoLongerAllowsIsDropped() throws {
        _ = try writeGlass(true)
        var session = try openGood()
        _ = try requireApplied(try session.apply(.setCoverings(doorCovering)))
        #expect(try session.undo())
        try session.adoptRoom(try writeGlass(false))
        let layout = session.layout
        #expect(try session.redo())
        #expect(session.droppedStepNotice != nil)
        #expect(session.layout == layout)
        #expect(!session.canRedo && !session.canUndo)
    }

    // MARK: Proposed finishes (decision 766)

    @Test func undoOfSetSurfacesRestoresTheProposal() throws {
        var session = try openGood()
        let report = session.report
        let proposal = RoomSurfaces(
            wallFinishes: [
                WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, name: "Sage", source: .lab))
            ])
        _ = try requireApplied(try session.apply(.setSurfaces(proposal)))
        #expect(session.layout.proposedSurfaces == proposal)
        #expect(session.report == report)
        #expect(session.undoName == "Proposed Finishes")
        #expect(try store().layout(variant: "good").proposedSurfaces == proposal)
        #expect(try session.undo())
        #expect(session.layout.proposedSurfaces == nil)
        #expect(session.redoName == "Proposed Finishes")
        #expect(try store().layout(variant: "good").proposedSurfaces == nil)
        let lines = try store().history()
        #expect(lines.suffix(2).map(\.operation) == [.setSurfaces(proposal), .setSurfaces(nil)])
        #expect(lines.suffix(2).allSatisfy { $0.schemaVersion == 5 })
        #expect(try session.redo())
        #expect(session.layout.proposedSurfaces == proposal)
    }

    // MARK: Proposed coverings (decision 883)

    @Test func undoOfSetCoveringsRestoresTheProposal() throws {
        var session = try openGood()
        let report = session.report
        let proposal = [
            OpeningCovering(
                openingID: "window-2", covering: WindowCovering(type: .woodBlind, mount: .inside, source: .lab))
        ]
        _ = try requireApplied(try session.apply(.setCoverings(proposal)))
        #expect(session.layout.proposedCoverings == proposal)
        #expect(session.report == report)
        #expect(session.undoName == "Proposed Coverings")
        #expect(try session.undo())
        #expect(session.layout.proposedCoverings == nil)
        #expect(try store().layout(variant: "good").proposedCoverings == nil)
        let lines = try store().history()
        #expect(lines.suffix(2).map(\.operation) == [.setCoverings(proposal), .setCoverings(nil)])
        #expect(lines.suffix(2).allSatisfy { $0.schemaVersion == 10 })
        #expect(try session.redo())
        #expect(session.layout.proposedCoverings == proposal)
    }

    // MARK: Ignored findings (decision 1404)

    private func openChairInSwing() throws -> (EditSession, FindingIdentity) {
        let store = try store()
        let session = try EditSession.open(
            store: store, variant: "chair-in-door-swing", room: try PreparedRoom(store.room()), profiles: [])
        let index = try #require(
            session.report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        return (session, try #require(session.report.findingIdentities[index]))
    }

    /// One step holding a request's edit and an ignore undoes and redoes whole, each line at the version that first
    /// holds what it says (decisions 1202 and 1404).
    @Test(arguments: [true, false])
    func anEditAndAnIgnoreAreOneStep(requested: Bool) throws {
        var (session, identity) = try openChairInSwing()
        let original = session.layout
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let ignore = try #require(session.ignoreOperation(for: identity, note: nil, at: date))
        let table = try #require(session.layout.item("coffee-table-1")).position
        let move = EditOperation.move(itemID: "coffee-table-1", position: Vec2(x: table.x - 0.05, z: table.z))
        let request = requested ? EditRequestRecord(words: "Made-up words", requested: move) : nil
        _ = try requireApplied(try session.apply([move, ignore], named: "Made-up Step", at: date, request: request))
        #expect(session.undoName == "Made-up Step")
        #expect(session.report.isValid)
        let edited = session.layout
        #expect(edited.ignoredFindings?.count == 1)

        #expect(try session.undo())
        #expect(session.layout == original)
        #expect(session.undoName == nil)
        #expect(try session.redo())
        #expect(session.layout == edited)

        let lines = try store().history()
        #expect(lines.count == 6)
        #expect(lines.prefix(2).map(\.operation) == [move, ignore])
        #expect(lines.prefix(2).allSatisfy { $0.request == request })
        let plain = HistoryEntry(timestamp: date, variant: "made-up", operation: move, actor: .user).schemaVersion
        #expect(
            lines.map(\.schemaVersion) == [
                requested ? HistoryEntry.conversationSchemaVersion : plain, HistoryEntry.ignoredFindingsSchemaVersion,
                plain, HistoryEntry.ignoredFindingsSchemaVersion, plain, HistoryEntry.ignoredFindingsSchemaVersion,
            ])
    }

    @Test func ignoringIsOneUndoableStep() throws {
        var (session, identity) = try openChairInSwing()
        let original = session.layout
        #expect(!session.report.isValid)
        let date = Date(timeIntervalSince1970: 1_800_000_000.125)
        let operation = try #require(session.ignoreOperation(for: identity, note: " Opens halfway. ", at: date))
        _ = try requireApplied(try session.apply(operation, at: date))
        #expect(session.report.isValid)
        #expect(session.undoName == "Ignore Door swing clear")
        let ignore = try #require(session.layout.ignoredFindings?.first)
        #expect(ignore.note == "Opens halfway." && ignore.ignoredAt == date)

        #expect(try session.undo())
        #expect(!session.report.isValid)
        #expect(session.layout == original)
        let lines = try store().history()
        #expect(lines.map(\.operation) == [operation, .restoreFinding(identity)])
        #expect(lines.allSatisfy { $0.schemaVersion == HistoryEntry.ignoredFindingsSchemaVersion })

        #expect(try session.redo())
        #expect(session.report.isValid)
        #expect(session.layout.ignoredFindings == [ignore])
        #expect(try store().layout(variant: "chair-in-door-swing").ignoredFindings == [ignore])
        #expect(try store().history().last?.operation == .ignoreFinding(ignore))

        _ = try requireApplied(try session.apply(.restoreFinding(identity)))
        #expect(session.undoName == "Restore Door swing clear")
        #expect(session.layout.ignoredFindings == nil)
        #expect(session.layout.schemaVersion == original.schemaVersion)
    }

    /// The session's report marks the finding `ignored`, and it can still be ignored again with another note.
    @Test func anIgnoredFindingIsIgnoredAgainWithANewNote() throws {
        var (session, identity) = try openChairInSwing()
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try requireApplied(
            try session.apply(try #require(session.ignoreOperation(for: identity, note: "First.", at: date))))
        #expect(session.report.finding(identity)?.status == .ignored)
        let first = try #require(session.layout.ignoredFindings?.first)
        _ = try requireApplied(
            try session.apply(try #require(session.ignoreOperation(for: identity, note: "Second.", at: date))))
        var expected = first
        expected.note = "Second."
        #expect(session.layout.ignoredFindings == [expected])
        #expect(session.report.isValid)
    }

    /// A finding that came back worse is ignored again at the value it has now.
    @Test func aWorseFindingIsIgnoredAgainAtItsNewValue() throws {
        var (session, identity) = try openChairInSwing()
        _ = try requireApplied(
            try session.apply(try #require(session.ignoreOperation(for: identity, note: nil, at: Date()))))
        let first = try #require(session.layout.ignoredFindings?.first?.value)
        let chair = try #require(session.layout.item("armchair-1")).position
        _ = try requireApplied(
            try session.apply(.move(itemID: "armchair-1", position: Vec2(x: chair.x, z: chair.z - 0.08))))
        #expect(session.report.finding(identity)?.status == .fail)
        _ = try requireApplied(
            try session.apply(try #require(session.ignoreOperation(for: identity, note: nil, at: Date()))))
        #expect(session.layout.ignoredFindings?.count == 1)
        #expect(try #require(session.layout.ignoredFindings?.first?.value) > first)
        #expect(session.report.finding(identity)?.status == .ignored)
    }

    /// Removing one of two accepted items shortens the ignore's list; undo brings back the item and the full list.
    @Test func undoOfRemovingAnAcceptedItemRestoresTheFullList() throws {
        var (session, identity) = try openChairInSwing()
        var plant = try #require(session.layout.item("plant-1"))
        plant.id = "plant-2"
        plant.position = Vec2(x: 3.3, z: 0.8)
        _ = try requireApplied(try session.apply(.place(item: plant)))
        _ = try requireApplied(
            try session.apply(try #require(session.ignoreOperation(for: identity, note: nil, at: Date()))))
        let full = try #require(session.layout.ignoredFindings?.first)
        #expect(full.acceptedItemIDs == ["armchair-1", "plant-2"])
        _ = try requireApplied(try session.apply(.remove(itemID: "plant-2")))
        var shorter = full
        shorter.acceptedItemIDs = ["armchair-1"]
        #expect(session.layout.ignoredFindings == [shorter])
        #expect(session.report.isValid)

        #expect(try session.undo())
        #expect(session.layout.item("plant-2") != nil)
        #expect(session.layout.ignoredFindings == [full])
        #expect(session.report.finding(identity)?.status == .ignored)
        #expect(try store().history().last?.operation == .ignoreFinding(full))
        #expect(try session.redo())
        #expect(session.layout.item("plant-2") == nil)
        #expect(session.layout.ignoredFindings == [shorter])
        #expect(try session.undo())
        #expect(session.layout.ignoredFindings == [full])
    }

    @Test func ignoreOperationIsNilForAPassingFinding() throws {
        let session = try openGood()
        let index = try #require(
            session.report.findings.firstIndex { $0.severity == .hard && $0.status == .pass })
        let identity = try #require(session.report.findingIdentities[index])
        #expect(session.ignoreOperation(for: identity, note: nil, at: Date()) == nil)
        var gone = identity
        gone.itemIDs = ["no-such-item"]
        #expect(session.ignoreOperation(for: gone, note: nil, at: Date()) == nil)
    }
}

/// Restore to Here (decision 1772), over `living-rect`'s layouts in a fresh fixture house.
final class EditSessionRestoreTests {
    private let directory: URL
    private let store: ProjectStore

    init() throws {
        directory = try temporaryDirectory()
        let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        store = try house.store(forRoom: "living-rect")
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    /// An item in a closet comes back into it, the report the one it had.
    @Test func anItemInAClosetComesBack() throws {
        let house = try FixtureHouse.build(at: directory.appending(path: "closets"), catalog: fixtureCatalog)
        let store = try house.store(forRoom: "bedroom-closets")
        var session = try EditSession.open(
            store: store, variant: "dresser-in-walk-in", room: try PreparedRoom(store.room()), profiles: [])
        guard case .applied = try session.apply(.setProfile(profileID: "japandi"), at: date(0)) else {
            Issue.record("the style was not applied")
            return
        }
        let (layout, report) = (session.layout, session.report)
        guard case .applied = try session.apply(.remove(itemID: "dresser-2"), at: date(1)),
            case .applied = try #require(try session.restore(toStepAt: date(0), at: date(2)))
        else {
            Issue.record("the layout was not restored")
            return
        }
        #expect(session.layout == layout)
        #expect(session.report == report)
        #expect(ClosetRegions.closetItems(of: session.layout, in: try store.room()).map(\.id) == ["dresser-2"])
    }

    private func open(_ variant: String = "good") throws -> EditSession {
        try EditSession.open(store: store, variant: variant, room: try PreparedRoom(store.room()), profiles: [])
    }

    private func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000.1234 + seconds) }

    /// Every line of an undo, a redo or a restore says so, the room type's too, and an ordinary edit's never does; the
    /// history then names each step (decision 1773).
    @Test func reversalsAreMarkedOnEveryLine() throws {
        var session = try open()
        let edits: [EditOperation] = [
            .move(itemID: "coffee-table-1", position: Vec2(x: 2.1, z: 2.4)), .lock(itemID: "coffee-table-1"),
        ]
        var seen = 0
        func newest() throws -> [HistoryEntry.Reversal?] {
            let lines = try store.history()
            defer { seen = lines.count }
            return lines.dropFirst(seen).map(\.reversal)
        }
        guard case .applied = try session.apply(edits, named: "Two edits", at: date(0)) else {
            Issue.record("the edits were not applied")
            return
        }
        #expect(try newest() == [nil, nil])
        #expect(try session.undo(at: date(1)))
        #expect(try newest() == [.undo, .undo])
        #expect(try session.redo(at: date(2)))
        #expect(try newest() == [.redo, .redo])
        #expect(try session.restore(toStepAt: date(1), at: date(3)) != nil)
        #expect(try newest() == [.restore, .restore])
        #expect(try session.setRoomType(.bedroom, at: date(4)) != nil)
        #expect(try newest() == [nil])
        #expect(try session.undo(at: date(5)))
        #expect(try newest() == [.undo])
        #expect(try session.redo(at: date(6)))
        #expect(try newest() == [.redo])
        let kind = "Changed the room type from Living room to Bedroom"
        let steps = try LayoutHistory.read(variant: "good", in: store).steps
        #expect(
            steps.map { HistoryText.lines($0) } == [
                ["Redid: \(kind)"], ["Undid: \(kind)"], [kind], ["Restored an earlier layout"],
                ["Redid: Moved coffee-table-1", "Redid: Locked coffee-table-1"],
                ["Undid: Moved coffee-table-1", "Undid: Locked coffee-table-1"],
                ["Moved coffee-table-1", "Locked coffee-table-1"],
            ])
    }

    /// An edit that changes nothing would leave a line whose undo writes none, so it is no step (decision 1773).
    @Test func anEditThatChangesNothingIsNoStep() throws {
        var session = try open()
        guard case .applied = try session.apply(.lock(itemID: "sofa-1"), at: date(0)) else {
            Issue.record("the lock was not applied")
            return
        }
        let lines = try store.history()
        guard case .applied = try session.apply(.lock(itemID: "sofa-1"), at: date(1)),
            case .applied = try session.apply(
                [.lock(itemID: "sofa-1"), .lock(itemID: "sofa-1")], named: "Lock twice", at: date(2))
        else {
            Issue.record("the second lock was refused")
            return
        }
        #expect(try store.history() == lines)
        #expect(try session.undo(at: date(3)))
        #expect(!session.canUndo)
    }

    /// Every kind of change a layout holds, a step each: every step comes back exactly, whatever was done since, and is
    /// itself one step to undo.
    @Test func everyStepComesBackExactly() throws {
        var session = try open("chair-in-door-swing")
        let index = try #require(
            session.report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        let identity = try #require(session.report.findingIdentities[index])
        let ignore = try #require(session.ignoreOperation(for: identity, note: "Made-up note", at: date(0)))
        let zone = try #require(session.layout.zones.first)
        let purpose: ZonePurpose = zone.purpose == .reading ? .media : .reading
        let sofa = try #require(session.layout.item("sofa-1"))
        let operations: [EditOperation] = [
            ignore, .move(itemID: "coffee-table-1", position: Vec2(x: 2.1, z: 2.4)),
            .rotate(itemID: "sofa-1", yawDegrees: 17),
            .resize(itemID: "rug-1", size: ItemSize(width: 2, depth: 1.5, height: 0.01)),
            .setPiece(
                itemID: "sofa-1", piece: PieceAssignment(pieceID: "made-up-sofa", kind: .sofa, size: sofa.size)),
            .setSurfaces(
                RoomSurfaces(wallFinishes: [
                    WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, name: "Sage", source: .lab))
                ])),
            .setCoverings([
                OpeningCovering(
                    openingID: "window-2", covering: WindowCovering(type: .woodBlind, mount: .inside, source: .lab))
            ]),
            .setZonePurpose(zoneID: zone.id, purpose: purpose), .setProfile(profileID: "japandi"),
            .lock(itemID: "sofa-1"), .remove(itemID: "armchair-1"),
        ]
        var left: [Layout] = []
        for (step, operation) in operations.enumerated() {
            guard case .applied = try session.apply(operation, at: date(Double(step))) else {
                Issue.record("\(operation) was not applied")
                return
            }
            left.append(session.layout)
        }
        #expect(Set(left.map(\.items.count)).count == 2)
        let room = try store.room()
        for (step, layout) in left.enumerated().reversed() {
            let before = session.layout
            let lines = try store.history()
            let outcome = try session.restore(toStepAt: date(Double(step)), at: date(100 + Double(step)))
            guard case .applied = outcome else {
                Issue.record("step \(step): \(String(describing: outcome))")
                continue
            }
            #expect(session.layout == layout)
            #expect(try store.layout(variant: "chair-in-door-swing") == layout)
            // The earlier lines all stay, and the restore's own follow them.
            #expect(try store.history().prefix(lines.count) == lines[...])
            guard before != layout else { continue }
            #expect(try store.history().count > lines.count)
            #expect(session.undoName == EditSession.restoreStepName)
            #expect(try session.undo())
            #expect(session.layout == before)
            #expect(try session.redo())
            #expect(session.layout == layout)
        }
        #expect(try store.room() == room)
    }

    /// The history's steps, read back from the file, find their layouts, an undo's own step included.
    @Test func theStepsReadFromTheFileFindTheirLayouts() throws {
        var session = try open()
        let original = session.layout
        _ = try session.apply(.lock(itemID: "sofa-1"))
        let locked = session.layout
        Thread.sleep(forTimeInterval: 0.005)
        #expect(try session.undo())
        let steps = try LayoutHistory.read(variant: "good", in: store).steps
        #expect(steps.map { session.layout(afterStepAt: $0.date) } == [original, locked])
        #expect(steps.allSatisfy { $0.editsLayout })
    }

    @Test func aStepOfAnotherSessionIsNotHeld() throws {
        var first = try open()
        _ = try first.apply(.lock(itemID: "sofa-1"), at: date(0))
        var second = try open()
        let lines = try store.history().count
        #expect(second.layout(afterStepAt: date(0)) == nil)
        #expect(try second.restore(toStepAt: date(0)) == nil)
        #expect(try store.history().count == lines && !second.canUndo)
    }

    @Test func aStepTheRoomNoLongerAllowsIsRefused() throws {
        func glass(_ glazed: Bool) throws -> PreparedRoom {
            let room = try store.room()
            let answer = RoomAnswer.glazed(openingID: "door-1", glazed: glazed)
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            return try PreparedRoom(try store.room())
        }
        _ = try glass(true)
        var session = try open()
        let covering = OpeningCovering(
            openingID: "door-1", covering: WindowCovering(type: .roller, mount: .outside, source: .lab))
        _ = try session.apply(.setCoverings([covering]), at: date(0))
        _ = try session.apply(.setCoverings(nil), at: date(1))
        try session.adoptRoom(try glass(false))
        let layout = session.layout
        let lines = try store.history().count
        guard case .invalid = try session.restore(toStepAt: date(0)) else {
            Issue.record("A covering on a door with no glass was put back")
            return
        }
        #expect(session.layout == layout && session.undoName == "Proposed Coverings")
        #expect(try store.history().count == lines)
        #expect(try store.layout(variant: "good") == layout)
    }

    @Test func onlyAsManyLayoutsAreHeldAsUndoSteps() throws {
        var session = try open()
        session.undoLimit = 2
        for step in 0..<3 {
            let operation: EditOperation = step % 2 == 0 ? .lock(itemID: "sofa-1") : .unlock(itemID: "sofa-1")
            _ = try session.apply(operation, at: date(Double(step)))
        }
        #expect((0..<3).map { session.layout(afterStepAt: date(Double($0))) != nil } == [false, true, true])
    }
}

/// Counts a test's write calls across threads.
private final class WriteCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// The calls before this one.
    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count - 1
    }
}
