import Foundation
import Synchronization
import Testing

@testable import AtelierCore

/// The history's rare branches, reached through `ProjectStore`'s replaceable system calls: short and interrupted
/// writes, a failed flush, short and failed reads of the file's end, and a history that is not a file.
struct HistoryFailureTests {
    private let entry = HistoryEntry(
        timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", operation: .unlock(itemID: "a"),
        actor: .user)

    /// A new project holding one history entry, and its `history.jsonl`.
    private func project() throws -> (directory: URL, store: ProjectStore, history: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let package = directory.appendingPathComponent("Living.atelier")
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try store.append(entry)
        return (directory, store, package.appendingPathComponent("history.jsonl"))
    }

    /// The system calls with `write`, `pread`, `fsync` or `ftruncate` replaced for the first `times` calls of each
    /// replaced one.
    private func calls(
        write: (@Sendable (Int32, UnsafeRawPointer?, Int) -> Int)? = nil,
        pread: (@Sendable (Int32, UnsafeMutableRawPointer?, Int, off_t) -> Int)? = nil,
        fsync: (@Sendable (Int32) -> Int32)? = nil,
        ftruncate: (@Sendable (Int32, off_t) -> Int32)? = nil,
        times: Int = 1
    ) -> POSIXCalls {
        let writes = Countdown(times)
        let reads = Countdown(times)
        let flushes = Countdown(times)
        let truncations = Countdown(times)
        let system = POSIXCalls.system
        return POSIXCalls(
            write: { write != nil && writes.take() ? write!($0, $1, $2) : system.write($0, $1, $2) },
            pread: { pread != nil && reads.take() ? pread!($0, $1, $2, $3) : system.pread($0, $1, $2, $3) },
            fsync: { fsync != nil && flushes.take() ? fsync!($0) : system.fsync($0) },
            ftruncate: { ftruncate != nil && truncations.take() ? ftruncate!($0, $1) : system.ftruncate($0, $1) })
    }

    @Test func aShortWriteIsUndoneAndThrows() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try Data(contentsOf: history)
        let short = ProjectStore(
            url: store.url,
            posix: calls(write: { descriptor, bytes, count in POSIXCalls.system.write(descriptor, bytes, count / 2) }))
        #expect(throws: ProjectStoreError.self) { try short.append(entry) }
        #expect(try Data(contentsOf: history) == before)
        #expect(try store.history() == [entry])
    }

    @Test func anInterruptedWriteIsRetried() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let interrupted = ProjectStore(
            url: store.url,
            posix: calls(
                write: { _, _, _ in
                    errno = EINTR
                    return -1
                }, times: 3))
        try interrupted.append(entry)
        #expect(try store.history() == [entry, entry])
    }

    @Test func aFailedFlushTakesTheLineBackSoARetryDoesNotRecordItTwice() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let before = try Data(contentsOf: history)
        let failing = ProjectStore(
            url: store.url,
            posix: calls(fsync: { _ in
                errno = EIO
                return -1
            }))
        #expect(throws: ProjectStoreError.self) { try failing.append(entry) }
        #expect(try Data(contentsOf: history) == before)
        // The retry records the entry once.
        try failing.append(entry)
        #expect(try store.history() == [entry, entry])
    }

    /// The re-review's N4: when the flush fails and so does the truncate that should take the line back, the line
    /// stays in the file, so the error says the entry may have been recorded rather than inviting a blind retry.
    @Test func aFailedFlushThatCannotBeTakenBackSaysTheEntryMayBeRecorded() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let stuck = ProjectStore(
            url: store.url,
            posix: calls(
                fsync: { _ in
                    errno = EIO
                    return -1
                },
                ftruncate: { _, _ in
                    errno = EROFS
                    return -1
                }))
        let error = try #require(throws: ProjectStoreError.self) { try stuck.append(entry) }
        guard case .appendUnconfirmed(let path, let reason) = error else {
            Issue.record("expected appendUnconfirmed, got \(error)")
            return
        }
        #expect(path == history.path)
        #expect(reason.contains(String(cString: strerror(EIO))))
        #expect(error.description.contains("may have been recorded"), "\(error.description)")
        // The line is in the file; a caller that reads the history first sees it.
        #expect(try store.history() == [entry, entry])
    }

    @Test(arguments: [false, true])
    func anAppendThatCannotReadTheFileEndWritesNothing(fails: Bool) throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Leave a fragment, so the append must find the last complete line.
        try (Data(contentsOf: history) + Data("{\"schemaVersion\":1,\"time".utf8)).write(to: history)
        let before = try Data(contentsOf: history)
        let blind = ProjectStore(
            url: store.url,
            posix: calls(
                pread: { _, _, _, _ in
                    if fails { errno = EIO }
                    return fails ? -1 : 0
                }))
        #expect(throws: ProjectStoreError.self) { try blind.append(entry) }
        #expect(try Data(contentsOf: history) == before)
    }

    @Test func anInterruptedReadOfTheFileEndIsRetried() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try (Data(contentsOf: history) + Data("{\"schemaVersion\":1,\"time".utf8)).write(to: history)
        let interrupted = ProjectStore(
            url: store.url,
            posix: calls(
                pread: { _, _, _, _ in
                    errno = EINTR
                    return -1
                }, times: 2))
        try interrupted.append(entry)
        let read = try store.readHistory()
        #expect(read.entries == [entry, entry])
        #expect(!read.droppedFragment)
    }

    @Test func aHistoryThatIsADirectoryThrowsInsteadOfCrashing() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.removeItem(at: history)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: false)
        let error = try #require(throws: ProjectStoreError.self) { try store.history() }
        #expect(error.description.contains("history.jsonl"))
        #expect(throws: ProjectStoreError.self) { try store.append(entry) }
    }

    @Test func aFailedReadOfTheHistoryThrows() throws {
        let (directory, store, _) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        let failing = ProjectStore(
            url: store.url,
            posix: calls(pread: { _, _, _, _ in
                errno = EIO
                return -1
            }))
        #expect(throws: ProjectStoreError.self) { try failing.history() }
    }

    @Test func historyLinesValidateAgainstTheirSchema() throws {
        let (directory, store, history) = try project()
        defer { try? FileManager.default.removeItem(at: directory) }
        try store.append(
            HistoryEntry(timestamp: Date(), variant: "main", operation: .remove(itemID: "b"), actor: .designer))
        try store.append(
            HistoryEntry(
                timestamp: Date(), variant: "main", roomType: RoomTypeChange(from: .livingRoom, to: .bedroom),
                actor: .user))
        let lines = try Data(contentsOf: history).split(separator: UInt8(ascii: "\n"))
        #expect(lines.count == 3)
        for line in lines {
            let issues = JSONSchemaValidator.validate(
                Data(line), against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues == [], "\(String(decoding: line, as: UTF8.self))")
        }
    }
}

/// A room-type line (decision 290): its own shape and version, read back as written, and refused as newer by a build
/// that reads only version 1.
struct RoomTypeHistoryTests {
    private let roomTypeLine = HistoryEntry(
        timestamp: Date(timeIntervalSince1970: 1_800_000_000), variant: "main",
        roomType: RoomTypeChange(from: .livingRoom, to: .homeOffice), actor: .user)

    @Test func aRoomTypeLineIsVersionTwoAndAnEditLineStaysVersionOne() throws {
        #expect(roomTypeLine.schemaVersion == 2)
        #expect(roomTypeLine.operation == nil)
        #expect(roomTypeLine.roomTypeChange == RoomTypeChange(from: .livingRoom, to: .homeOffice))
        let edit = HistoryEntry(timestamp: Date(), variant: "main", operation: .lock(itemID: "a"), actor: .user)
        #expect(edit.schemaVersion == 1)
        #expect(edit.roomTypeChange == nil)
        let text = String(decoding: try ContractCoding.encoder.encode(roomTypeLine), as: UTF8.self)
        #expect(text.contains("\"roomType\""))
        #expect(!text.contains("\"operation\""))
        #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(text.utf8)) == roomTypeLine)
    }

    @Test func aLineWithBothOrNeitherIsRefused() throws {
        let both = """
            {"actor":"user","operation":{"itemID":"a","type":"lock"},"roomType":{"from":"bedroom","to":"other"},\
            "schemaVersion":2,"timestamp":"2026-12-05T00:00:00Z","variant":"main"}
            """
        let neither = """
            {"actor":"user","schemaVersion":2,"timestamp":"2026-12-05T00:00:00Z","variant":"main"}
            """
        for text in [both, neither] {
            #expect(throws: DecodingError.self) {
                try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(text.utf8))
            }
            #expect(
                !JSONSchemaValidator.validate(
                    Data(text.utf8), against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                ).isEmpty)
        }
    }

    /// A build that reads version 1 checks a line's version before decoding it, so it refuses a room-type line as newer
    /// rather than as malformed, and still reads an edit's line (decision 290).
    @Test func aVersionOneReaderRefusesARoomTypeLineAsNewer() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living room", room: Samples.room)
        let line = try ContractCoding.encoder.encode(roomTypeLine)
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "line", found: 2, supported: 1)) {
            _ = try store.decode(HistoryEntry.self, from: line, file: "line", supported: 1)
        }
        let edit = HistoryEntry(timestamp: Date(), variant: "main", operation: .lock(itemID: "a"), actor: .user)
        let editLine = try ContractCoding.encoder.encode(edit)
        #expect(
            try store.decode(HistoryEntry.self, from: editLine, file: "line", supported: 1).operation
                == .lock(itemID: "a"))
    }

    /// This build refuses a line newer than it reads the same way.
    @Test func aStoreReadsTheLineBackAndRefusesANewerOne() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let package = directory.appendingPathComponent("Living.atelier")
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try store.append(roomTypeLine)
        #expect(try store.history() == [roomTypeLine])
        var newer = roomTypeLine
        let current = HistoryEntry.currentSchemaVersion
        newer.schemaVersion = current + 1
        try store.append(newer)
        #expect(
            throws: ProjectStoreError.newerSchemaVersion(
                file: "history.jsonl line 2", found: current + 1, supported: current)
        ) {
            try store.history()
        }
    }
}

/// A count that runs down once per `take()`, shared across threads.
private final class Countdown: Sendable {
    private let remaining: Mutex<Int>

    init(_ count: Int) {
        remaining = Mutex(count)
    }

    /// Whether any count was left, taking one.
    func take() -> Bool {
        remaining.withLock { count in
            guard count > 0 else { return false }
            count -= 1
            return true
        }
    }
}
