import AtelierCore
import Foundation
import Testing

/// A layout's title, and the manifest version it raises (decision 1865).
struct ProjectStoreRenameTests {
    private func store() throws -> ProjectStore {
        let folder = FileManager.default.temporaryDirectory.appending(path: "rename-\(UUID().uuidString).atelier")
        let store = try ProjectStore.create(at: folder, name: "Made-up", room: Samples.room)
        try store.addVariant(named: "cozy", copying: "main")
        return store
    }

    @Test func aTitleRaisesTheVersionAndItsRemovalLowersIt() throws {
        let store = try store()
        defer { try? FileManager.default.removeItem(at: store.url) }
        let before = try store.manifest()
        #expect(before.schemaVersion == 1)
        try store.renameVariant("cozy", to: "By the window")
        let renamed = try store.manifest()
        #expect(renamed.schemaVersion == 2)
        #expect(renamed.titles == ["cozy": "By the window"])
        #expect(renamed.variants.map(\.name) == before.variants.map(\.name))
        #expect(renamed.variants.map(\.file) == before.variants.map(\.file))
        #expect(try store.layout(variant: "cozy").name == "cozy")
        try store.setActiveVariant("cozy")
        #expect(try store.manifest().titles == renamed.titles)
        try store.renameVariant("cozy", to: "cozy")
        #expect(try store.manifest().schemaVersion == 1)
        try store.renameVariant("main", to: "First")
        try store.removeVariant(named: "main")
        #expect(try store.manifest().schemaVersion == 1)
    }

    @Test func aNameInUseIsRefusedAndNothingIsWritten() throws {
        let store = try store()
        defer { try? FileManager.default.removeItem(at: store.url) }
        try store.renameVariant("cozy", to: "Window")
        let before = try store.manifest()
        #expect(throws: ProjectStoreError.variantExists(name: "WINDOW")) {
            try store.renameVariant("main", to: "WINDOW")
        }
        #expect(throws: ProjectStoreError.variantExists(name: "Cozy")) { try store.renameVariant("main", to: "Cozy") }
        #expect(throws: ProjectStoreError.variantExists(name: "Window")) {
            try store.addVariant(named: "Window", copying: nil)
        }
        #expect(throws: ProjectStoreError.unknownVariant(name: "gone")) { try store.renameVariant("gone", to: "x") }
        #expect(try store.manifest() == before)
    }
}
