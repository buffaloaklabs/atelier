import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A layout's history read from its room's `history.jsonl` (decisions 1525 and 1526), over a store of its own.
final class LayoutHistoryTests {
    private let directory: URL
    private let store: ProjectStore
    /// After every layout here was made.
    private let start = Date(timeIntervalSinceNow: 3600)

    init() throws {
        directory = try temporaryDirectory()
        let room = try fixtureCatalog.room("living-rect")
        store = try ProjectStore.create(at: directory.appending(path: "Living.atelier"), name: "Living", room: room)
        try store.addVariant(named: "other", layout: try store.layout(variant: "main"))
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func append(
        _ operations: [EditOperation], to variant: String = "main", at seconds: Double,
        actor: HistoryEntry.Actor = .user, request: EditRequestRecord? = nil
    ) throws {
        let date = start.addingTimeInterval(seconds)
        try store.append(
            operations.map {
                HistoryEntry(timestamp: date, variant: variant, operation: $0, actor: actor, request: request)
            })
    }

    private func read(_ variant: String = "main", limit: Int = LayoutHistory.pageSize) throws -> LayoutHistory {
        try LayoutHistory.read(variant: variant, in: store, limit: limit)
    }

    private func words(_ history: LayoutHistory) -> [[String]] { history.steps.map { HistoryText.lines($0) } }

    @Test func aNewLayoutHasNoSteps() throws {
        #expect(try read() == LayoutHistory(steps: []))
    }

    @Test func linesOfOneTimeAreOneStepNewestFirst() throws {
        try append([.lock(itemID: "sofa-1")], at: 0)
        try append(
            [.move(itemID: "a", position: Vec2(x: 1, z: 1)), .rotate(itemID: "a", yawDegrees: 90)], at: 1,
            actor: .solver)
        let history = try read()
        #expect(words(history) == [["Moved a", "Turned a to 90°"], ["Locked sofa-1"]])
        #expect(history.steps.map(\.actor) == [.solver, .user])
        #expect(history.steps.map(\.id) == [3, 1])
        #expect(!history.hasEarlier)
    }

    @Test func aRequestIsTheStepsOwn() throws {
        let request = EditRequestRecord(words: "lock  the sofa", requested: .lock(itemID: "sofa-1"))
        try append([.lock(itemID: "sofa-1")], at: 0, request: request)
        try append([.unlock(itemID: "sofa-1")], at: 0)
        // The same time, but only one of them was asked for in words.
        #expect(try read().steps.map(\.request) == [nil, "lock the sofa"])
    }

    @Test func anotherLayoutsEditsAreLeftOutAndTheRoomsChangesAreNot() throws {
        try append([.lock(itemID: "sofa-1")], to: "other", at: 0)
        try store.append(
            HistoryEntry(
                timestamp: start.addingTimeInterval(1), variant: "other",
                roomType: RoomTypeChange(from: .livingRoom, to: .bedroom), actor: .user))
        try store.append(
            HistoryEntry(
                timestamp: start.addingTimeInterval(2), variant: "other", roomAnswer: .ceilingHeight(2.4384),
                actor: .user))
        #expect(
            words(try read()) == [
                ["Set the ceiling to 8′ 0″"], ["Changed the room type from Living room to Bedroom"],
            ])
        #expect(try read("other").steps.count == 3)
    }

    /// A layout given a deleted one's name does not show its steps, and one a room update made starts with the update.
    @Test func whatCameBeforeTheLayoutWasMadeIsLeftOut() throws {
        try append([.lock(itemID: "sofa-1")], at: -7200)
        let update = RoomUpdateRecord(
            importID: "20261224-100000", foundRoom: "Made-up Living", floor: nil, sourceUID: nil,
            beforeFile: "room-before-20261224-100000.json", addedVariants: ["other"])
        try store.append(
            HistoryEntry(
                timestamp: start.addingTimeInterval(-7100), variant: "main", roomUpdate: update, actor: .user))
        #expect(try read().steps.isEmpty)
        #expect(words(try read("other")) == [["Updated the room from a newer plan, adding other"]])
    }

    @Test func badLinesAreCountedAndHideNothing() throws {
        try append([.lock(itemID: "a")], at: 0)
        let url = store.url.appending(path: "history.jsonl")
        let newer = "{\"schemaVersion\":\(HistoryEntry.currentSchemaVersion + 1)}\n"
        try Data(try Data(contentsOf: url) + Data((newer + "not json\n" + newer).utf8)).write(to: url)
        try append([.unlock(itemID: "a")], at: 1)
        let history = try read()
        #expect(words(history) == [["Unlocked a"], ["Locked a"]])
        #expect(history.newerLines == 2 && history.unreadableLines == 1)
        #expect(
            HistoryText.skipped(history)
                == "2 lines written by a newer version of Drawing Room are not shown. "
                + "1 line of the room's history can't be read.")
        #expect(HistoryText.skipped(LayoutHistory(steps: [])) == nil)
    }

    /// The limit counts steps, not lines, and the lines of the last step are all there.
    @Test func theLimitKeepsWholeSteps() throws {
        for step in 0..<4 {
            try append([.lock(itemID: "a\(step)"), .lock(itemID: "b\(step)")], at: Double(step))
        }
        let two = try read(limit: 2)
        #expect(words(two) == [["Locked a3 and b3"], ["Locked a2 and b2"]])
        #expect(two.hasEarlier)
        let all = try read(limit: 4)
        #expect(all.steps.count == 4 && !all.hasEarlier)
    }

    @Test func noMoreThanTheMostStepsAreRead() throws {
        try store.append(
            (0...LayoutHistory.maximumSteps).map {
                HistoryEntry(
                    timestamp: start.addingTimeInterval(Double($0)), variant: "main", operation: .lock(itemID: "a"),
                    actor: .user)
            })
        let history = try read(limit: .max)
        #expect(history.steps.count == LayoutHistory.maximumSteps && history.hasEarlier)
    }

    /// A layout with few steps does not read the whole of a room's long history: older lines wait for a larger limit.
    @Test func otherLayoutsLinesAreReadOnlySoFar() throws {
        let lines = 2 * LayoutHistory.linesPerStep
        try append([.lock(itemID: "old")], at: 0)
        for step in 1..<lines { try append([.lock(itemID: "a")], to: "other", at: Double(step)) }
        try append([.lock(itemID: "b"), .lock(itemID: "c")], at: Double(lines))
        let near = try read(limit: 2)
        #expect(words(near) == [["Locked b and c"]])
        #expect(near.hasEarlier)
        let far = try read(limit: 3)
        #expect(words(far) == [["Locked b and c"], ["Locked old"]])
        #expect(!far.hasEarlier)
    }

    /// The bound never cuts a step in two.
    @Test func aStepLongerThanTheBoundIsReadWhole() throws {
        let count = LayoutHistory.linesPerStep + 10
        try append((0..<count).map { .lock(itemID: "item-\($0)") }, at: 0)
        let history = try read(limit: 1)
        #expect(history.steps.map(\.changes.count) == [count])
        #expect(!history.hasEarlier)
    }

    @Test func aHistoryThatIsNotAFileThrows() throws {
        let url = store.url.appending(path: "history.jsonl")
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        #expect(throws: ProjectStoreError.self) { try self.read() }
    }
}
