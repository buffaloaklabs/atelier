import Foundation
import Synchronization
import Testing

@testable import AtelierCore

/// Every write into a project package goes through its `FileCoordinating` (decision 753).
struct FileCoordinationTests {
    /// Records each file a write was coordinated at, by its name, and writes through.
    final class RecordingCoordinator: FileCoordinating {
        let written = Mutex<[String]>([])

        func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
            written.withLock { $0.append(url.lastPathComponent) }
            try body(url)
        }
    }

    /// Refuses every write, as a coordinator that could not get access would.
    struct RefusingCoordinator: FileCoordinating {
        struct Refused: Error, LocalizedError {
            var errorDescription: String? { "coordination refused" }
        }

        func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
            throw Refused()
        }
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test func storeWritesGoThroughTheCoordinator() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = RecordingCoordinator()
        let package = directory.appendingPathComponent("Living.atelier")
        let store = try ProjectStore.create(at: package, name: "Living", room: Samples.room, coordinator: recorder)
        #expect(
            Set(recorder.written.withLock { $0 })
                == ["room.json", "main.json", "history.jsonl", "project.json"])
        recorder.written.withLock { $0.removeAll() }

        let reopened = ProjectStore(url: package, coordinator: recorder)
        let main = try reopened.layout(variant: "main")
        var next = main
        next.name = "Next"
        try reopened.save(layout: next, variant: "main", expecting: main)
        try reopened.append(
            HistoryEntry(timestamp: Date(), variant: "main", operation: .remove(itemID: "x"), actor: .user))
        #expect(recorder.written.withLock { $0 } == ["main.json", "project.json", "history.jsonl"])
        _ = store
    }

    @Test func defaultStoreIsUncoordinated() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living", room: Samples.room)
        #expect(store.coordinator is UncoordinatedFiles)
        #expect(ProjectStore(url: store.url).coordinator is UncoordinatedFiles)
    }

    @Test func aRefusedCoordinationIsUnwritable() throws {
        let directory = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let package = directory.appendingPathComponent("Living.atelier")
        _ = try ProjectStore.create(at: package, name: "Living", room: Samples.room)
        let refused = ProjectStore(url: package, coordinator: RefusingCoordinator())
        let main = try refused.layout(variant: "main")
        #expect(
            throws: ProjectStoreError.unwritable(
                path: package.appendingPathComponent("designs/main.json").path, reason: "coordination refused")
        ) {
            try refused.save(layout: main, variant: "main", expecting: main)
        }
    }
}
