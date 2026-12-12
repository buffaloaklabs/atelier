import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// iCloud's conflict copies (`room 2.json` beside `room.json`), each test in a fixture house of its own (decision 752).
final class ConflictCopiesTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private var package: URL { house.url.appending(path: "living-rect.atelier") }

    private func copy(_ file: String, as name: String) throws -> URL {
        let target = package.appending(path: name)
        try FileManager.default.copyItem(at: package.appending(path: file), to: target)
        return target
    }

    private func names(_ urls: [URL]) -> [String] {
        let base = package.resolvingSymlinksInPath().path + "/"
        return urls.map { String($0.resolvingSymlinksInPath().path.dropFirst(base.count)) }.sorted()
    }

    @Test func findsACopyBesideItsOriginal() throws {
        _ = try copy("room.json", as: "room 2.json")
        _ = try copy("history.jsonl", as: "history 3.jsonl")
        _ = try copy("designs/good.json", as: "designs/good 2.json")
        #expect(
            names(ConflictCopies.find(in: package, listed: [])) == [
                "designs/good 2.json", "history 3.jsonl", "room 2.json",
            ])
        #expect(
            names(try house.conflictCopies(forRoom: "living-rect"))
                == names(ConflictCopies.find(in: package, listed: [])))
        #expect(try house.conflictCopies(forRoom: "bedroom-rect").isEmpty)
    }

    @Test func ignoresAListedVariantFile() throws {
        _ = try copy("designs/good.json", as: "designs/good 2.json")
        #expect(ConflictCopies.find(in: package, listed: ["designs/good 2.json"]).isEmpty)
    }

    @Test func ignoresANameWithoutTheSpace() throws {
        _ = try copy("designs/good.json", as: "designs/good-2.json")
        _ = try copy("designs/good.json", as: "designs/good2.json")
        _ = try copy("room.json", as: "room 2a.json")
        #expect(ConflictCopies.find(in: package, listed: []).isEmpty)
    }

    @Test func ignoresACopyWithNoOriginal() throws {
        _ = try copy("designs/good.json", as: "designs/lost 2.json")
        #expect(ConflictCopies.find(in: package, listed: []).isEmpty)
    }

    @Test func findsTheHousesOwnCopies() throws {
        try FileManager.default.copyItem(
            at: house.url.appending(path: "house.json"), to: house.url.appending(path: "house 2.json"))
        #expect(house.conflictCopies().map(\.lastPathComponent) == ["house 2.json"])
    }

    @Test func readersNeverOpenACopy() throws {
        let store = try house.store(forRoom: "living-rect")
        let original = try store.room()
        var other = original
        other.ceilingHeight += 1
        try ContractCoding.encoder.encode(other).write(to: package.appending(path: "room 2.json"))
        try ContractCoding.encoder.encode(try store.manifest()).write(to: package.appending(path: "project 2.json"))
        #expect(try store.room() == original)
        #expect(try house.rooms().first { $0.slug == "living-rect" }?.problem == nil)
        #expect(house.unlistedRooms().isEmpty)
    }
}
