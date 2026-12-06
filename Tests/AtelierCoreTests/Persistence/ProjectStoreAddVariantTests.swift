import Foundation
import Synchronization
import Testing

@testable import AtelierCore

/// `ProjectStore.addVariant(named:layout:)`: a new variant holding a given layout, which never overwrites one.
struct ProjectStoreAddVariantTests {
    private let directory: URL
    private let catalog = FixtureCatalog(root: fixturesRoot)

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func livingRect() throws -> ProjectStore {
        try ProjectStore.create(
            at: directory.appending(path: "Living.atelier"), name: "Living", room: try catalog.room("living-rect"))
    }

    @Test func addVariantWritesTheLayout() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try livingRect()
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let info = try store.addVariant(named: "japandi-20261205-1432", layout: layout)
        #expect(info.file == "designs/japandi-20261205-1432.json")
        let read = try store.layout(variant: "japandi-20261205-1432")
        #expect(read.name == "japandi-20261205-1432")
        #expect(read.id == "\(layout.roomID)-japandi-20261205-1432")
        #expect(read.items == layout.items)
        #expect(try store.manifest().variants.map(\.name) == ["main", "japandi-20261205-1432"])
    }

    @Test func addVariantRefusesATakenName() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try livingRect()
        let good = try catalog.layout(room: "living-rect", variant: "good")
        try store.addVariant(named: "none-20261205-1432", layout: good)
        let file = directory.appending(path: "Living.atelier/designs/none-20261205-1432.json")
        let before = try Data(contentsOf: file)
        #expect(throws: ProjectStoreError.variantExists(name: "none-20261205-1432")) {
            try store.addVariant(
                named: "none-20261205-1432", layout: try catalog.layout(room: "living-rect", variant: "no-lamps"))
        }
        #expect(try Data(contentsOf: file) == before)
    }

    @Test func addVariantRefusesAnInvalidLayout() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try livingRect()
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        layout.items.append(layout.items.first { $0.id == "sofa-1" }!)
        #expect {
            try store.addVariant(named: "doubled", layout: layout)
        } throws: { error in
            guard case ProjectStoreError.invalid = error else { return false }
            return true
        }
        #expect(try store.manifest().variants.map(\.name) == ["main"])
        let designs = try FileManager.default.contentsOfDirectory(
            atPath: directory.appending(path: "Living.atelier/designs").path)
        #expect(designs == ["main.json"])
    }

    @Test func addVariantRefusesAnotherRoomsLayout() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try livingRect()
        let bedroom = try catalog.layout(room: "bedroom-rect", variant: "good")
        #expect {
            try store.addVariant(named: "bedroom", layout: bedroom)
        } throws: { error in
            guard case ProjectStoreError.wrongRoom = error else { return false }
            return true
        }
    }

    @Test func concurrentAddsOfOneNameLeaveOne() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try livingRect()
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let successes = Mutex(0)
        DispatchQueue.concurrentPerform(iterations: 8) { _ in
            if (try? store.addVariant(named: "together", layout: layout)) != nil {
                successes.withLock { $0 += 1 }
            }
        }
        #expect(successes.withLock { $0 } == 1)
        #expect(try store.manifest().variants.map(\.name) == ["main", "together"])
    }
}
