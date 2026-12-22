import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct FixtureHouseTests {
    @Test func theHouseListsEveryFixtureRoomInOrder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        let rooms = try house.rooms()
        #expect(rooms.map(\.slug) == fixtureCatalog.rooms())
        #expect(rooms.count == 10)
        #expect(rooms.allSatisfy { $0.problem == nil })
        #expect(rooms.map(\.name) == fixtureCatalog.rooms())
        #expect(try house.manifest().name == "Fixture House")
    }

    @Test func everyLayoutIsAVariantAndGoodIsActive() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        let store = try house.store(forRoom: "living-rect")
        let manifest = try store.manifest()
        // Every fixture layout of the room: 35 since the style samples (decision 284).
        #expect(manifest.variants.count == fixtureCatalog.layouts(forRoom: "living-rect").count)
        #expect(manifest.variants.count == 35)
        // The style samples keep the profile they were solved under, so the studio judges each under its style.
        #expect(try store.layout(variant: "style-japandi").provenance.profileID == "japandi")
        #expect(try store.layout(variant: "style-none").provenance.profileID == nil)
        #expect(Set(manifest.variants.map(\.name)) == Set(fixtureCatalog.layouts(forRoom: "living-rect")))
        #expect(manifest.activeVariant == "good")
        #expect(!manifest.variants.contains { $0.name == "main" })
        #expect(try store.layout(variant: "good") == fixtureCatalog.layout(room: "living-rect", variant: "good"))
        for room in fixtureCatalog.rooms() {
            #expect(try house.store(forRoom: room).manifest().activeVariant == "good")
        }
    }

    @Test func buildingTwiceAtTheSameURLSucceeds() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "house")
        try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        let house = try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        #expect(try house.manifest().rooms == fixtureCatalog.rooms())
    }

    /// A first write of `house.json` that failed leaves a folder holding only the lock, which is cleared (decision 476).
    @Test func aFolderHoldingOnlyTheLockIsCleared() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "house")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try Data().write(to: url.appending(path: House.lockFile))
        let house = try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        #expect(try house.manifest().rooms == fixtureCatalog.rooms())
    }

    @Test func buildingOverAnUnrelatedDirectoryThrowsAndLeavesIt() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "notes.txt")
        try Data("keep me".utf8).write(to: file)
        #expect(throws: (any Error).self) { try FixtureHouse.build(at: directory, catalog: fixtureCatalog) }
        #expect(try Data(contentsOf: file) == Data("keep me".utf8))
    }

    /// The owner's own house is never cleared, even one named as the fixture house is.
    @Test func buildingAtTheStandardURLThrowsAndLeavesIt() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "house")
        try FixtureHouse.build(at: url, catalog: fixtureCatalog)
        #expect(throws: HouseError.self) {
            try FixtureHouse.build(at: url, catalog: fixtureCatalog, standardURL: directory.appending(path: "house/"))
        }
        #expect(try House.open(at: url).manifest().rooms == fixtureCatalog.rooms())
    }

    @Test func buildingOverAnotherHouseThrowsAndLeavesIt() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "house")
        let other = try House.openOrCreate(at: url, name: "Elm Street")
        #expect(throws: (any Error).self) { try FixtureHouse.build(at: url, catalog: fixtureCatalog) }
        #expect(try other.manifest() == HouseManifest(name: "Elm Street", rooms: []))
    }

    @Test func theFixtureHouseCarriesTheFixturePieces() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        let pieces = try PieceCatalog(house: house).pieces()
        #expect(pieces.count == 5)
        #expect(pieces == (try fixtureCatalog.pieces()).pieces)
        #expect(PieceCatalog(house: house).url == house.url.appending(path: "pieces"))
    }
}
