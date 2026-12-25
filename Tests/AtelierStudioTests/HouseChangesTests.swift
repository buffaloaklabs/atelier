import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Which change a changed file in the house makes (decision 754), over a fixture house of each test's own.
final class HouseChangesTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func classify(_ relative: String) throws -> HouseChange? {
        HouseChange.classify(house.url.appending(path: relative), in: house.url, rooms: try house.rooms())
    }

    @Test func classifiesEachHouseFile() throws {
        #expect(try classify("house.json") == .roomList)
        #expect(try classify("living-rect.atelier/room.json") == .room(slug: "living-rect"))
        #expect(try classify("living-rect.atelier/project.json") == .room(slug: "living-rect"))
        #expect(try classify("living-rect.atelier") == .room(slug: "living-rect"))
        #expect(try classify("living-rect.atelier/designs/good.json") == .variant(slug: "living-rect", variant: "good"))
        // A layout file the manifest does not name yet: a variant being added, so the room's list changes.
        #expect(try classify("living-rect.atelier/designs/new-one.json") == .room(slug: "living-rect"))
        // A package the house does not list is offered for Add Back.
        #expect(try classify("put-back.atelier") == .roomList)
        // The history alone, which the History group reads (decision 1527), and never a layout with it.
        #expect(try classify("living-rect.atelier/history.jsonl") == .history(slug: "living-rect"))
        // The piece catalog is read again too (decision 757).
        #expect(try classify("pieces/catalog.json") == .pieces)
        #expect(HouseChange.classify(directory.appending(path: "elsewhere.json"), in: house.url, rooms: []) == nil)
    }

    @Test func ignoresConflictCopiesAndTemporaryFiles() throws {
        let package = house.url.appending(path: "living-rect.atelier")
        try FileManager.default.copyItem(
            at: package.appending(path: "designs/good.json"), to: package.appending(path: "designs/good 2.json"))
        try FileManager.default.copyItem(
            at: package.appending(path: "room.json"), to: package.appending(path: "room 2.json"))
        #expect(try classify("living-rect.atelier/designs/good 2.json") == nil)
        #expect(try classify("living-rect.atelier/room 2.json") == nil)
        #expect(try classify("living-rect.atelier/designs/.good.json.1234.tmp") == nil)
        #expect(try classify("living-rect.atelier/.lock") == nil)
        #expect(try classify(".house.json.tmp") == nil)
        // A copy of `house.json` is shown in the sidebar, so the room list is read again (decision 757).
        #expect(try classify("house 2.json") == .roomList)
    }

    @Test func theStandInPostsToItsHandler() {
        let watcher = StandInHouseWatcher()
        let received = ReceivedChanges()
        watcher.post(.roomList)
        watcher.start { received.append($0) }
        watcher.post(.room(slug: "a"))
        watcher.stop()
        watcher.post(.roomList)
        #expect(received.all == [.room(slug: "a")])
        #expect(watcher.startCount == 1 && !watcher.isStarted)
    }

    final class ReceivedChanges: Sendable {
        private let changes = Mutex<[HouseChange]>([])
        func append(_ change: HouseChange) { changes.withLock { $0.append(change) } }
        var all: [HouseChange] { changes.withLock { $0 } }
    }
}
