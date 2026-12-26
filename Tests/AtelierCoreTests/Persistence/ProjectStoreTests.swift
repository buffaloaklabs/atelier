import Foundation
import Testing

@testable import AtelierCore

struct ProjectStoreTests {
    /// A fresh directory, and the project package URL inside it.
    private func scratch() throws -> (directory: URL, package: URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (directory, directory.appendingPathComponent("Living.atelier"))
    }

    /// A date with millisecond precision, which is what the files store.
    private let date = Date(timeIntervalSince1970: 1_790_000_000.125)

    @Test func createWritesTheExpectedFiles() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)

        let contents = try FileManager.default.contentsOfDirectory(atPath: package.path).sorted()
        #expect(contents == [".lock", "captures", "designs", "history.jsonl", "project.json", "room.json"])
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: package.appendingPathComponent("designs").path)
                == ["main.json"])
        #expect(try Data(contentsOf: package.appendingPathComponent("history.jsonl")).isEmpty)

        let manifest = try store.manifest()
        #expect(manifest.name == "Living room")
        #expect(manifest.activeVariant == "main")
        #expect(manifest.variants.map(\.file) == ["designs/main.json"])
        #expect(try store.room() == Samples.room)
        let layout = try store.layout(variant: "main")
        #expect(layout.items.isEmpty)
        #expect(layout.roomID == Samples.room.id)

        #expect(throws: ProjectStoreError.self) {
            try ProjectStore.create(at: package, name: "Again", room: Samples.room)
        }
    }

    /// A yaw a person typed, off every direction of the room, is saved and read back as it was (decision 1398).
    @Test func aFreeYawReloads() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var layout = Samples.layout
        layout.provenance.createdAt = date
        let index = try #require(layout.items.firstIndex { $0.id == "lamp-1" })
        layout.items[index].yawDegrees = 22.5
        try store.save(layout: layout, variant: "main")
        let reloaded = try ProjectStore(url: package).layout(variant: "main")
        #expect(reloaded.item("lamp-1")?.yawDegrees == 22.5)
        #expect(reloaded == layout)
    }

    @Test func saveAndReloadRoundTrips() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var layout = Samples.layout
        layout.provenance.createdAt = date
        try store.save(layout: layout, variant: "main")

        let reopened = ProjectStore(url: package)
        #expect(try reopened.layout(variant: "main") == layout)
        #expect(try reopened.room() == Samples.room)

        try reopened.save(layout: layout, variant: "Second pass")
        let manifest = try reopened.manifest()
        #expect(manifest.variants.map(\.name) == ["main", "Second pass"])
        #expect(try reopened.layout(variant: "Second pass") == layout)
        #expect(manifest.modifiedAt >= manifest.createdAt)

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: package.path).filter {
            $0.hasPrefix(".") && $0 != ".lock"
        }
        #expect(leftovers.isEmpty)
    }

    @Test func variantNamesBecomeSafeFileNames() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)

        let cozy = try store.addVariant(named: "Cozy / v2", copying: "main")
        #expect(cozy.file == "designs/cozy-v2.json")
        let clash = try store.addVariant(named: "cozy v2", copying: nil)
        #expect(clash.file == "designs/cozy-v2-2.json")
        let odd = try store.addVariant(named: "../../etc", copying: nil)
        #expect(odd.file == "designs/etc.json")
        let empty = try store.addVariant(named: "???", copying: nil)
        #expect(empty.file == "designs/variant.json")

        #expect(throws: ProjectStoreError.variantExists(name: "Cozy / v2")) {
            try store.addVariant(named: "Cozy / v2", copying: nil)
        }
        #expect(throws: ProjectStoreError.unknownVariant(name: "nope")) {
            try store.addVariant(named: "Fresh", copying: "nope")
        }

        try store.setActiveVariant("cozy v2")
        #expect(try store.manifest().activeVariant == "cozy v2")
        #expect(throws: ProjectStoreError.unknownVariant(name: "nope")) { try store.setActiveVariant("nope") }
        let files = try FileManager.default.contentsOfDirectory(atPath: package.appendingPathComponent("designs").path)
        #expect(files.sorted() == ["cozy-v2-2.json", "cozy-v2.json", "etc.json", "main.json", "variant.json"])
    }

    @Test func historyAppendsOneLinePerEntry() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let entries = [
            HistoryEntry(
                timestamp: date, variant: "main", operation: .move(itemID: "sofa-1", position: Vec2(x: 1, z: 2)),
                actor: .user),
            HistoryEntry(
                timestamp: date.addingTimeInterval(1), variant: "main", operation: .tryAlternative(scope: .room),
                actor: .designer),
        ]
        for entry in entries {
            try store.append(entry)
        }
        let text = try String(contentsOf: package.appendingPathComponent("history.jsonl"), encoding: .utf8)
        #expect(text.hasSuffix("\n"))
        #expect(text.split(separator: "\n").count == 2)
        #expect(try store.history() == entries)
    }

    @Test func newerSchemaVersionIsRefused() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let manifestURL = package.appendingPathComponent("project.json")
        var text = try String(contentsOf: manifestURL, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"schemaVersion\" : 1", with: "\"schemaVersion\" : 7")
        try Data(text.utf8).write(to: manifestURL)

        let error = try #require(throws: ProjectStoreError.self) { try store.manifest() }
        #expect(
            error
                == .newerSchemaVersion(file: "project.json", found: 7, supported: ProjectManifest.currentSchemaVersion))
        #expect(error.description.contains("newer"))
    }

    @Test func missingRoomFileIsAReadableError() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try FileManager.default.removeItem(at: package.appendingPathComponent("room.json"))

        let error = try #require(throws: ProjectStoreError.self) { try store.room() }
        #expect(error == .missingFile(file: "room.json", project: package.path))
        #expect(error.description == "The project at \(package.path) has no room.json.")
    }

    // MARK: - Removing a variant

    @Test func removeVariantDropsItsFileAndEntry() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let added = try store.addVariant(named: "Cozy", copying: "main")
        try store.removeVariant(named: "Cozy")
        #expect(try store.manifest().variants.map(\.name) == ["main"])
        #expect(!FileManager.default.fileExists(atPath: package.appendingPathComponent(added.file).path))
    }

    @Test func removeVariantRefusesTheActiveAndTheLast() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        #expect(throws: ProjectStoreError.activeVariant(name: "main")) { try store.removeVariant(named: "main") }
        try store.addVariant(named: "Cozy", copying: nil)
        try store.setActiveVariant("Cozy")
        try store.removeVariant(named: "main")
        #expect(throws: ProjectStoreError.activeVariant(name: "Cozy")) { try store.removeVariant(named: "Cozy") }
        #expect(throws: ProjectStoreError.unknownVariant(name: "nope")) { try store.removeVariant(named: "nope") }
    }

    /// The active variant goes with another made active in the same write, or not at all (decision 1640).
    @Test func removeVariantHandsTheActiveOneOver() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let added = try store.addVariant(named: "Cozy", copying: "main")
        #expect(throws: ProjectStoreError.unknownVariant(name: "nope")) {
            try store.removeVariant(named: "main", activating: "nope")
        }
        #expect(throws: ProjectStoreError.activeVariant(name: "main")) {
            try store.removeVariant(named: "main", activating: "main")
        }
        #expect(try store.manifest().variants.count == 2)
        try store.removeVariant(named: "main", activating: "Cozy")
        #expect(try store.manifest().variants.map(\.name) == ["Cozy"])
        #expect(try store.manifest().activeVariant == "Cozy")
        #expect(FileManager.default.fileExists(atPath: package.appendingPathComponent(added.file).path))
        // One that is not active leaves the active one alone.
        try store.addVariant(named: "Third", copying: "Cozy")
        try store.addVariant(named: "Fourth", copying: "Cozy")
        try store.removeVariant(named: "Third", activating: "Fourth")
        #expect(try store.manifest().activeVariant == "Cozy")
    }

    /// Recording the layout shown again writes nothing, so another Mac is told of nothing (decision 1641).
    @Test func makingTheActiveVariantActiveWritesNothing() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let file = package.appendingPathComponent("project.json")
        let old = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
        try store.setActiveVariant("main")
        let date = try FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date
        #expect(date == old)
    }

    /// The manifest forbids an only variant that is not active, so `lastVariant` needs a hand-edited manifest.
    @Test func removeVariantRefusesTheOnlyVariantOfAHandEditedManifest() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var manifest = try store.manifest()
        manifest.activeVariant = "elsewhere"
        try ContractCoding.encoder.encode(manifest).write(to: package.appendingPathComponent("project.json"))
        #expect(throws: ProjectStoreError.lastVariant(name: "main")) { try store.removeVariant(named: "main") }
        #expect(try store.manifest().variants.map(\.name) == ["main"])
    }

    /// Two variants naming one file need a hand-edited manifest; removing either would delete the other's layout.
    @Test func removeVariantRefusesAFileAnotherVariantNames() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var manifest = try store.manifest()
        manifest.variants.append(VariantInfo(name: "Copy", file: "designs/main.json", createdAt: date))
        try ContractCoding.encoder.encode(manifest).write(to: package.appendingPathComponent("project.json"))
        #expect(
            throws: ProjectStoreError.sharedVariantFile(
                variant: "Copy", file: "designs/main.json", otherVariant: "main")
        ) {
            try store.removeVariant(named: "Copy")
        }
        #expect(try store.manifest() == manifest)
        #expect(FileManager.default.fileExists(atPath: package.appendingPathComponent("designs/main.json").path))
    }

    /// The manifest is written before the file goes, so a file that cannot be deleted is left as an orphan, which no
    /// manifest lists, and the removal still succeeds.
    @Test func removeVariantSucceedsWhenItsFileCannotBeDeleted() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let added = try store.addVariant(named: "Cozy", copying: "main")
        // `unlink` refuses a directory (EPERM), an error other than ENOENT.
        let file = package.appendingPathComponent(added.file)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try store.removeVariant(named: "Cozy")
        #expect(try store.manifest().variants.map(\.name) == ["main"])
    }

    @Test func setRoomTypeChangesOnlyTheType() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let before = try store.manifest().modifiedAt
        let original = Samples.room.roomType
        let other: RoomType = original == .bedroom ? .homeOffice : .bedroom
        try store.setRoomType(other, expecting: original)
        var expected = Samples.room
        expected.roomType = other
        #expect(try store.room() == expected)
        #expect(try store.manifest().modifiedAt >= before)
        // Read again from a new store, as a relaunch would.
        #expect(try ProjectStore(url: package).room().roomType == other)
    }

    /// Refuses every write of the manifest.
    private struct ManifestRefused: FileCoordinating {
        func coordinateWriting(at url: URL, _ accessor: (URL) throws -> Void) throws {
            if url.lastPathComponent == ProjectStore.manifestFile { throw CocoaError(.fileWriteNoPermission) }
            try accessor(url)
        }
    }

    /// The type is saved, so a manifest that then cannot take the new date is no failure (decision 1520).
    @Test func aRoomTypeWhoseManifestCannotBeDatedIsStillASave() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let before = try store.manifest()
        let original = Samples.room.roomType
        let other: RoomType = original == .bedroom ? .homeOffice : .bedroom
        try ProjectStore(url: package, coordinator: ManifestRefused()).setRoomType(other, expecting: original)
        #expect(try store.room().roomType == other)
        #expect(try store.manifest() == before)
    }

    /// So is a layout (decision 1566); a new variant the manifest cannot list is still refused.
    @Test func aLayoutWhoseManifestCannotBeDatedIsStillASave() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try store.save(layout: Samples.layout, variant: "main")
        let before = try store.manifest()
        var layout = Samples.layout
        layout.name = "Another made-up name"
        let refusing = ProjectStore(url: package, coordinator: ManifestRefused())
        try refusing.save(layout: layout, variant: "main")
        #expect(try store.layout(variant: "main").name == layout.name)
        #expect(try store.manifest() == before)
        #expect(throws: ProjectStoreError.self) { try refusing.save(layout: layout, variant: "another") }
        #expect(try store.manifest() == before)
    }

    /// A manifest that cannot be read is found before anything is written.
    @Test func aRoomTypeIsNotWrittenUnderAnUnreadableManifest() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        try Data("not a manifest".utf8).write(to: package.appending(path: ProjectStore.manifestFile))
        let original = Samples.room.roomType
        let other: RoomType = original == .bedroom ? .homeOffice : .bedroom
        #expect(throws: ProjectStoreError.self) { try store.setRoomType(other, expecting: original) }
        #expect(try store.room().roomType == original)
    }

    @Test func setRoomTypeRefusesWhenTheFileHoldsAnotherType() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        let original = Samples.room.roomType
        let stale: RoomType = original == .other ? .bedroom : .other
        #expect(throws: ProjectStoreError.roomTypeChanged(expected: stale.rawValue, found: original.rawValue)) {
            try store.setRoomType(.diningRoom, expecting: stale)
        }
        #expect(try store.room().roomType == original)
    }
    /// A save carries the layout it was read as; a file that changed since is refused and left as it is (decision 750).
    @Test func saveRefusesALayoutChangedOnDisk() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var a = Samples.layout
        a.provenance.createdAt = date
        try store.save(layout: a, variant: "main")
        let readA = try store.layout(variant: "main")
        var b = readA
        b.items.removeAll { $0.id == "lamp-1" }
        try store.save(layout: b, variant: "main", expecting: readA)
        var c = readA
        c.items.removeAll { $0.id == "tv-1" }
        #expect(throws: ProjectStoreError.layoutChanged(variant: "main")) {
            try store.save(layout: c, variant: "main", expecting: readA)
        }
        #expect(try store.layout(variant: "main") == b)
    }

    /// Expecting no layout means the variant must not exist yet (decision 750).
    @Test func saveExpectingNilRefusesAnExistingVariant() throws {
        let (directory, package) = try scratch()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(at: package, name: "Living room", room: Samples.room)
        var layout = Samples.layout
        layout.provenance.createdAt = date
        #expect(throws: ProjectStoreError.layoutChanged(variant: "main")) {
            try store.save(layout: layout, variant: "main", expecting: nil)
        }
        #expect(try store.layout(variant: "main").items.isEmpty)
        try store.save(layout: layout, variant: "second", expecting: nil)
        #expect(try store.layout(variant: "second") == layout)
    }
}
