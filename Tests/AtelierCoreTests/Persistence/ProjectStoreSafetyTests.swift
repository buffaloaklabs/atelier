import Foundation
import Testing

@testable import AtelierCore

/// Hostile manifests, concurrent writers, interrupted creation, and what the store hands back.
struct ProjectStoreSafetyTests {
    private func scratch() throws -> (directory: URL, package: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory, directory.appendingPathComponent("Living.atelier"))
    }

    /// Rewrites the manifest's first variant to point at `file`.
    private func pointFirstVariant(of package: URL, at file: String) throws {
        let url = package.appendingPathComponent("project.json")
        var manifest = try ContractCoding.decoder.decode(ProjectManifest.self, from: Data(contentsOf: url))
        manifest.variants[0].file = file
        try ContractCoding.encoder.encode(manifest).write(to: url)
    }

    @Test(arguments: [
        "designs/../room.json", "/etc/passwd", "designs/nested/main.json", "designs/.json", "room.json",
        "designs/Main.json", "designs/\(String(repeating: "a", count: 81)).json",
    ])
    func unsafeVariantFilesAreRefused(_ file: String) throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try pointFirstVariant(of: package, at: file)
        let error = try #require(throws: ProjectStoreError.self) { try store.manifest() }
        #expect(error == .unsafeVariantFile(variant: "main", file: file))
        #expect(error.description.contains("main") && error.description.contains(file))
    }

    @Test func aSymlinkOutOfThePackageIsRefused() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let outside = directory.appendingPathComponent("outside.json")
        try FileManager.default.copyItem(at: package.appendingPathComponent("designs/main.json"), to: outside)
        try FileManager.default.createSymbolicLink(
            at: package.appendingPathComponent("designs/escape.json"), withDestinationURL: outside)
        try pointFirstVariant(of: package, at: "designs/escape.json")
        #expect(throws: ProjectStoreError.unsafeVariantFile(variant: "main", file: "designs/escape.json")) {
            try store.layout(variant: "main")
        }
        #expect(throws: ProjectStoreError.unsafeVariantFile(variant: "main", file: "designs/escape.json")) {
            try store.save(layout: try store.layout(variant: "main"), variant: "main")
        }
    }

    @Test func concurrentAppendsKeepEveryLine() async throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<50 {
                group.addTask {
                    try store.append(
                        HistoryEntry(
                            timestamp: Date(timeIntervalSince1970: 1_790_000_000 + Double(index)), variant: "main",
                            operation: .lock(itemID: "item-\(index)"), actor: .user))
                }
            }
            try await group.waitForAll()
        }
        let history = try store.history()
        #expect(history.count == 50)
        #expect(Set(history.map(\.timestamp)).count == 50)
    }

    @Test func concurrentVariantsAreAllKept() async throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { try store.addVariant(named: "Option \(index)", copying: nil) }
            }
            try await group.waitForAll()
        }
        let manifest = try store.manifest()
        #expect(manifest.variants.count == 21)
        let files = try FileManager.default.contentsOfDirectory(atPath: package.appendingPathComponent("designs").path)
        #expect(files.count == 21)
        #expect(Set(manifest.variants.map(\.file)).count == 21)
    }

    @Test func createFinishesAnInterruptedCreate() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        // A create that stopped after writing the room: the directory exists, the manifest does not.
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(Samples.room).write(to: package.appendingPathComponent("room.json"))
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        #expect(try store.manifest().activeVariant == "main")
        #expect(try store.layout(variant: "main").items.isEmpty)
        #expect(try store.history().isEmpty)
        #expect(throws: ProjectStoreError.alreadyExists(path: package.path)) {
            try ProjectStore.create(at: package, name: "Again", room: Samples.room)
        }
    }

    @Test func historyLinesCarryTheirVersionAndNewerOnesAreRefused() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try store.append(
            HistoryEntry(
                timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", operation: .unlock(itemID: "a"),
                actor: .solver))
        let url = package.appendingPathComponent("history.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("\"schemaVersion\":1"))
        let current = HistoryEntry.currentSchemaVersion
        let newer = text.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":\(current + 1)")
        try Data((text + newer).utf8)
            .write(to: url)
        #expect(
            throws: ProjectStoreError.newerSchemaVersion(
                file: "history.jsonl line 2", found: current + 1, supported: current)
        ) {
            try store.history()
        }
    }

    /// Showing the history survives what `readHistory()` refuses (decision 1525).
    @Test func visitingTheHistoryHandsOverBadLinesAndStopsWhenAsked() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let entries = ["a", "b"].map {
            HistoryEntry(timestamp: date, variant: "main", operation: .unlock(itemID: $0), actor: .user)
        }
        try store.append(entries)
        let url = package.appendingPathComponent("history.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        let newer = "{\"schemaVersion\":\(HistoryEntry.currentSchemaVersion + 1)}\n"
        try Data((text + "not json\n\n" + newer + "{\"schemaVersion\":1").utf8).write(to: url)

        var numbers: [Int] = []
        var lines: [HistoryLine] = []
        try store.visitHistoryFromNewest {
            numbers.append($0)
            lines.append($1)
            return true
        }
        // The fragment and the empty line are skipped, and the numbers are the file's.
        #expect(numbers == [5, 3, 2, 1])
        #expect(lines == [.newer, .unreadable, .entry(entries[1]), .entry(entries[0])])

        var visited = 0
        try store.visitHistoryFromNewest { _, _ in
            visited += 1
            return visited < 2
        }
        #expect(visited == 2)

        try FileManager.default.removeItem(at: url)
        #expect(throws: ProjectStoreError.missingFile(file: "history.jsonl", project: package.path)) {
            try store.visitHistoryFromNewest { _, _ in true }
        }
    }

    @Test func roomAndLayoutComeBackValidatedAndSaveChecksTheRoom() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var clockwise = Samples.room
        clockwise.outline.reverse()
        try ContractCoding.encoder.encode(clockwise).write(to: package.appendingPathComponent("room.json"))
        #expect(try store.room().outlinePolygon.isCounterclockwiseFromAbove)

        var elsewhere = Samples.layout
        elsewhere.roomID = "another-room"
        #expect(throws: ProjectStoreError.wrongRoom(layoutRoom: "another-room", projectRoom: Samples.room.id)) {
            try store.save(layout: elsewhere, variant: "main")
        }

        // `save` refuses what `layout(variant:)` would refuse, and writes nothing.
        let before = try Data(contentsOf: package.appendingPathComponent("designs/main.json"))
        var broken = Samples.layout
        broken.items[0].size.width = -1
        let refusal = try #require(throws: ProjectStoreError.self) { try store.save(layout: broken, variant: "main") }
        guard case .invalid(let refusedFile, _) = refusal else {
            Issue.record("expected .invalid, got \(refusal)")
            return
        }
        #expect(refusedFile == "designs/main.json")
        #expect(try Data(contentsOf: package.appendingPathComponent("designs/main.json")) == before)

        // A bad file on disk is refused when read.
        try ContractCoding.encoder.encode(broken).write(to: package.appendingPathComponent("designs/main.json"))
        let error = try #require(throws: ProjectStoreError.self) { try store.layout(variant: "main") }
        guard case .invalid(let file, _) = error else {
            Issue.record("expected .invalid, got \(error)")
            return
        }
        #expect(file == "designs/main.json")
    }

    @Test(arguments: [
        ("Salon d'été", "designs/salon-d-ete.json"),
        ("Ωμέγα", "designs/omega.json"),
        ("Гостиная", "designs/gostinaa.json"),
    ])
    func nonASCIINamesAreTransliterated(_ name: String, _ file: String) throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        #expect(try store.addVariant(named: name, copying: nil).file == file)
    }

    @Test func longNamesAreCappedAt80Characters() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let long = String(repeating: "Wide open plan ", count: 12)
        let first = try store.addVariant(named: long, copying: nil)
        let second = try store.addVariant(named: long + "!", copying: nil)
        for info in [first, second] {
            let stem = URL(fileURLWithPath: info.file).deletingPathExtension().lastPathComponent
            #expect(stem.count <= 80, "\(stem)")
            #expect(!stem.hasSuffix("-") || stem.hasSuffix("-2"))
        }
        #expect(first.file != second.file)
        #expect(second.file.hasSuffix("-2.json"))
        #expect(try store.manifest().variants.count == 3)
    }

    // MARK: Symlinks, interrupted writes and concurrent creation

    @Test func aSymlinkedHistoryIsRefusedAndItsTargetUntouched() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let outside = directory.appendingPathComponent("outside.jsonl")
        try Data("untouched\n".utf8).write(to: outside)
        let history = package.appendingPathComponent("history.jsonl")
        try FileManager.default.removeItem(at: history)
        try FileManager.default.createSymbolicLink(at: history, withDestinationURL: outside)
        #expect(throws: ProjectStoreError.self) {
            try store.append(
                HistoryEntry(
                    timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main",
                    operation: .lock(itemID: "a"), actor: .user))
        }
        #expect(throws: ProjectStoreError.self) { try store.history() }
        #expect(try String(contentsOf: outside, encoding: .utf8) == "untouched\n")
    }

    @Test func aSymlinkedLockIsRefused() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let outside = directory.appendingPathComponent("outside.lock")
        try Data().write(to: outside)
        try? FileManager.default.removeItem(at: package.appendingPathComponent(".lock"))
        try FileManager.default.createSymbolicLink(
            at: package.appendingPathComponent(".lock"), withDestinationURL: outside)
        #expect(throws: ProjectStoreError.self) { try store.setActiveVariant("main") }
    }

    @Test func aSymlinkedDesignsDirectoryIsRefusedAndItsTargetUntouched() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let layout = try store.layout(variant: "main")
        let outside = directory.appendingPathComponent("elsewhere")
        let designs = package.appendingPathComponent("designs")
        try FileManager.default.moveItem(at: designs, to: outside)
        try FileManager.default.createSymbolicLink(at: designs, withDestinationURL: outside)
        let before = try FileManager.default.contentsOfDirectory(atPath: outside.path).sorted()
        let original = try Data(contentsOf: outside.appendingPathComponent("main.json"))

        #expect(throws: ProjectStoreError.unsafeVariantFile(variant: "main", file: "designs/main.json")) {
            try store.save(layout: layout, variant: "main")
        }
        #expect(throws: ProjectStoreError.self) { try store.addVariant(named: "Other", copying: nil) }
        #expect(throws: ProjectStoreError.self) { try store.layout(variant: "main") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).sorted() == before)
        #expect(try Data(contentsOf: outside.appendingPathComponent("main.json")) == original)
    }

    @Test func aSymlinkedCapturesDirectoryStopsCreate() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let outside = directory.appendingPathComponent("elsewhere")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: package.appendingPathComponent("captures"), withDestinationURL: outside)
        #expect(throws: ProjectStoreError.self) {
            try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        }
    }

    @Test func aTrailingFragmentIsSkippedAndReported() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let entry = HistoryEntry(
            timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", operation: .unlock(itemID: "a"),
            actor: .user)
        try store.append(entry)
        let url = package.appendingPathComponent("history.jsonl")
        let whole = try Data(contentsOf: url)
        try (whole + Data("{\"schemaVersion\":1,\"time".utf8)).write(to: url)

        let read = try store.readHistory()
        #expect(read.entries == [entry])
        #expect(read.droppedFragment)
        #expect(try store.history() == [entry])

        // The next append starts a fresh line after cutting the fragment away.
        try store.append(entry)
        let after = try store.readHistory()
        #expect(after.entries == [entry, entry])
        #expect(!after.droppedFragment)
    }

    @Test func aBrokenLineInTheMiddleIsStillAnError() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try Data("{not json}\n".utf8).write(to: package.appendingPathComponent("history.jsonl"))
        #expect(throws: ProjectStoreError.self) { try store.history() }
    }

    @Test func createFinishesOnlyWhatThisStoreWrote() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: package.appendingPathComponent("notes.txt"))
        #expect(throws: ProjectStoreError.alreadyExists(path: package.path)) {
            try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        }
        #expect(try String(contentsOf: package.appendingPathComponent("notes.txt"), encoding: .utf8) == "mine")

        let empty = directory.appendingPathComponent("Empty.atelier")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(try ProjectStore.create(at: empty, name: "Empty", room: Samples.room).manifest().name == "Empty")
    }

    @Test func concurrentCreatesHaveOneWinner() async throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let outcomes = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<8 {
                group.addTask {
                    (try? ProjectStore.create(at: package, name: "Project \(index)", room: Samples.room)) != nil
                }
            }
            return await group.reduce(into: [Bool]()) { $0.append($1) }
        }
        #expect(outcomes.filter { $0 }.count == 1)
        #expect(try ProjectStore(url: package).manifest().variants.count == 1)
    }
}
