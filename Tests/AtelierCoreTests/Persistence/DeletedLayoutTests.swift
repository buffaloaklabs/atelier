import Foundation
import Testing

@testable import AtelierCore

/// Deleting a layout into the Trash and bringing it back (decisions 2093 to 2095). A folder beside the package stands in
/// for the Trash.
struct DeletedLayoutTests {
    private let directory: URL
    private let trash: URL
    private let store: ProjectStore

    /// A project of `main`, active, and `Cozy`, which holds the sample layout and is called "Reading corner".
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        trash = directory.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living room", room: Samples.room)
        try store.addVariant(named: "Cozy", layout: Samples.layout)
        try store.renameVariant("Cozy", to: "Reading corner")
        try store.append(
            HistoryEntry(timestamp: Date(), variant: "Cozy", operation: .lock(itemID: "lamp-1"), actor: .user))
    }

    private struct Refused: Error, LocalizedError { var errorDescription: String? { "The volume has no Trash." } }

    private func url(_ file: String) -> URL { store.url.appendingPathComponent(file) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func toTrash(_ file: URL) throws -> URL? {
        let target = trash.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.moveItem(at: file, to: target)
        return target
    }

    /// Finder's Put Back.
    private func putBack(_ removed: RemovedVariant) throws {
        try FileManager.default.moveItem(at: try #require(removed.movedTo), to: url(removed.info.file))
    }

    private var designs: [String] {
        get throws { try FileManager.default.contentsOfDirectory(atPath: url("designs").path).sorted() }
    }

    @Test func aDeletedLayoutComesBackWhole() throws {
        let listed = try store.manifest()
        let layout = try store.layout(variant: "Cozy")
        let bytes = try Data(contentsOf: url("designs/cozy.json"))
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        #expect(removed.info == listed.variants[1] && removed.contents == bytes)
        #expect(try store.manifest().variants.map(\.name) == ["main"] && designs == ["main.json"])
        #expect(try Data(contentsOf: #require(removed.movedTo)) == bytes)
        #expect(try store.unlistedLayouts() == UnlistedLayouts())

        try putBack(removed)
        let found = try store.unlistedLayouts()
        #expect(found.layouts.map(\.info) == [listed.variants[1]] && found.layouts.map(\.layout) == [layout])
        #expect(found.unusableCount == 0)
        #expect(try store.restoreVariant(file: "designs/cozy.json") == listed.variants[1])
        var manifest = try store.manifest()
        manifest.modifiedAt = listed.modifiedAt
        #expect(manifest == listed)
        #expect(try store.layout(variant: "Cozy") == layout && Data(contentsOf: url("designs/cozy.json")) == bytes)
        #expect(try store.history().map(\.variant) == ["Cozy"])
    }

    /// An app from before this one drops what it does not know, and reads the rest (decision 2093).
    @Test func theManifestStaysReadableByAnOlderBuild() throws {
        try store.renameVariant("Cozy", to: "Cozy")
        _ = try store.removeVariant(named: "Cozy", moving: toTrash)
        let json = try String(contentsOf: url("project.json"), encoding: .utf8)
        #expect(json.contains("\"removed\"") && json.contains("\"schemaVersion\" : 1"))
    }

    @Test func aRefusedTrashChangesNothing() throws {
        let manifest = try store.manifest()
        #expect(
            throws: ProjectStoreError.moveFailed(variant: "Reading corner", reason: "The volume has no Trash.")
        ) {
            try store.removeVariant(named: "Cozy") { _ in throw Refused() }
        }
        #expect(try store.manifest() == manifest && store.layout(variant: "Cozy").items.count > 0)
        // The active one too, with what was active.
        #expect(throws: ProjectStoreError.self) {
            try store.removeVariant(named: "main", activating: "Cozy") { _ in throw Refused() }
        }
        #expect(try store.manifest() == manifest)
    }

    /// The Trash refuses and the manifest cannot be written back: the file is where it was, and offered.
    @Test func aRefusalThatCannotBeUndoneLeavesTheFile() throws {
        let package = store.url.path
        #expect(
            throws: ProjectStoreError.moveFailedUnlisted(variant: "Reading corner", reason: "The volume has no Trash.")
        ) {
            try store.removeVariant(named: "Cozy") { _ in
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: package)
                throw Refused()
            }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: package)
        #expect(try store.unlistedLayouts().layouts.map(\.info.displayName) == ["Reading corner"])
        try store.restoreVariant(file: "designs/cozy.json")
        #expect(try store.layout(variant: "Cozy").items == Samples.layout.items)
    }

    /// The manifest cannot be written: the file never moves.
    @Test func aManifestThatCannotBeWrittenKeepsTheLayout() throws {
        let manifest = try store.manifest()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.url.path) }
        #expect(throws: ProjectStoreError.self) {
            try store.removeVariant(named: "Cozy") { _ in
                Issue.record("moved")
                return nil
            }
        }
        #expect(try store.manifest() == manifest && designs == ["cozy.json", "main.json"])
    }

    /// A move that reports a failure after the file went is a deletion, so no listed file is ever missing.
    @Test func aMoveThatFailsAfterItMovedIsADeletion() throws {
        let removed = try store.removeVariant(named: "Cozy") { file in
            _ = try toTrash(file)
            throw Refused()
        }
        #expect(removed.movedTo == nil && removed.contents != nil)
        #expect(try store.manifest().variants.map(\.name) == ["main"])
        #expect(try store.restoreVariant(removed).displayName == "Reading corner")
        #expect(try store.layout(variant: "Cozy").items == Samples.layout.items)
    }

    @Test func undoTakesTheFileOutOfTheTrash() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        #expect(try store.restoreVariant(removed) == removed.info)
        #expect(try !exists(#require(removed.movedTo)))
        #expect(try store.manifest().removed == nil && store.unlistedLayouts() == UnlistedLayouts())
        // Again: it is in the room, so it comes back as another of its own name and overwrites nothing.
        let again = try store.restoreVariant(removed)
        #expect(again.file != removed.info.file && again.name == "Cozy 2" && again.title == "Reading corner 2")
        #expect(try store.manifest().variants.map(\.name) == ["main", "Cozy", "Cozy 2"])
    }

    /// The Trash was emptied, or holds something else by now: the layout is written again from what was kept, and what
    /// is in the Trash is left alone.
    @Test(arguments: [true, false]) func undoWithoutTheTrashedFile(emptied: Bool) throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        let trashed = try #require(removed.movedTo)
        try FileManager.default.removeItem(at: trashed)
        if !emptied { try Data("other".utf8).write(to: trashed) }
        try store.restoreVariant(removed)
        #expect(try Data(contentsOf: url("designs/cozy.json")) == removed.contents)
        #expect(emptied || (try? Data(contentsOf: trashed)) == Data("other".utf8))
        #expect(try designs == ["cozy.json", "main.json"])
    }

    /// Finder put the file back before Undo was clicked.
    @Test func undoAfterPutBack() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        try putBack(removed)
        #expect(try store.restoreVariant(removed) == removed.info)
        #expect(try designs == ["cozy.json", "main.json"])
    }

    /// Another file is at its place: it is not written over.
    @Test func undoNeverOverwritesAFile() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        try Data("another Mac's".utf8).write(to: url("designs/cozy.json"))
        let back = try store.restoreVariant(removed)
        #expect(back.name == "Cozy" && back.file != "designs/cozy.json")
        #expect(try Data(contentsOf: url("designs/cozy.json")) == Data("another Mac's".utf8))
        #expect(try Data(contentsOf: url(back.file)) == removed.contents)
        #expect(try store.unlistedLayouts().unusableCount == 1)
    }

    /// The manifest cannot be written after the file is back: it is offered, and nothing is lost.
    @Test func undoThatFailsHalfwayLeavesTheFileOffered() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.url.path)
        #expect(throws: ProjectStoreError.self) { try store.restoreVariant(removed) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.url.path)
        #expect(try store.unlistedLayouts().layouts.map(\.info) == [removed.info])
        #expect(try store.restoreVariant(removed) == removed.info)
    }

    /// A layout whose file does not fit the room any more is not put back or offered.
    @Test func aLayoutThatNoLongerFitsStaysWhereItIs() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        var room = try store.room()
        room.id = "another-room"
        try ContractCoding.encoder.encode(room).write(to: url("room.json"))
        #expect(throws: ProjectStoreError.self) { try store.restoreVariant(removed) }
        #expect(try exists(#require(removed.movedTo)) && designs == ["main.json"])
        try putBack(removed)
        #expect(try store.unlistedLayouts() == UnlistedLayouts(unusableCount: 1))
        #expect(throws: ProjectStoreError.self) { try store.restoreVariant(file: "designs/cozy.json") }
        #expect(try store.manifest().variants.map(\.name) == ["main"])
    }

    /// A layout made since under the same name keeps it, and its file is another one, so Put Back finds its place free.
    @Test func aNameTakenSinceIsNumbered() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        let since = try store.addVariant(named: "cozy", copying: "main")
        #expect(since.file == "designs/cozy-2.json")
        try putBack(removed)
        let back = try store.restoreVariant(file: removed.info.file)
        #expect(back.name == "Cozy 2" && back.title == "Reading corner")
        #expect(try store.layout(variant: "cozy").items.isEmpty)
        #expect(try store.layout(variant: "Cozy 2").items == Samples.layout.items)
    }

    /// Another layout is called what the deleted one was: the name its history is under stays.
    @Test func aTitleTakenSinceIsNumbered() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        try store.renameVariant("main", to: "Reading Corner")
        try putBack(removed)
        let back = try store.restoreVariant(file: removed.info.file)
        #expect(back.name == "Cozy" && back.title == "Reading corner 2")
    }

    /// What a crash leaves, a file no manifest ever named, is offered under the name in the file; an iCloud copy, a
    /// folder, a link and a file that is not a layout are not.
    @Test func onlyLayoutFilesAreOffered() throws {
        let removed = try store.removeVariant(named: "Cozy", moving: toTrash)
        var manifest = try store.manifest()
        manifest.removed = nil
        try ContractCoding.encoder.encode(manifest).write(to: url("project.json"))
        let bytes = try #require(removed.contents)
        for name in ["cozy.json", "main 2.json", "cozy 3.json", ".cozy.json.tmp", "Cozy.JSON.bak"] {
            try bytes.write(to: url("designs/\(name)"))
        }
        try Data("{}".utf8).write(to: url("designs/broken.json"))
        try FileManager.default.createDirectory(at: url("designs/folder.json"), withIntermediateDirectories: false)
        try FileManager.default.createSymbolicLink(at: url("designs/link.json"), withDestinationURL: url("room.json"))
        let found = try store.unlistedLayouts()
        #expect(found.layouts.map(\.info.file) == ["designs/cozy.json"] && found.unusableCount == 1)
        #expect(found.layouts.map(\.info.name) == ["Cozy"])
        for file in [
            "designs/main 2.json", "designs/main.json", "designs/link.json", "room.json", "designs/../room.json",
        ] {
            #expect(throws: ProjectStoreError.self, "\(file)") { try store.restoreVariant(file: file) }
        }
    }

    /// Two windows restore one file: the second is told, and it is listed once.
    @Test func aFileIsListedOnce() throws {
        try putBack(try store.removeVariant(named: "Cozy", moving: toTrash))
        try store.restoreVariant(file: "designs/cozy.json")
        #expect(throws: ProjectStoreError.self) { try store.restoreVariant(file: "designs/cozy.json") }
        #expect(try store.manifest().variants.count == 2)
    }
}
