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
        try Data((text + text.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":4")).utf8)
            .write(to: url)
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "history.jsonl line 2", found: 4, supported: 1)) {
            try store.history()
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

        var broken = Samples.layout
        broken.items[0].size.width = -1
        try store.save(layout: broken, variant: "main")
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
        ("日本", "designs/ri-ben.json"),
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
}
