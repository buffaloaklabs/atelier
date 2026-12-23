import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

/// `atelier capture magicplan --update` (decision 1049), over a made-up house in a temporary folder.
@Suite(.serialized)
struct CaptureMagicPlanUpdateCommandTests {
    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    /// A folder with `before/` and `after/` plans of `living-rect` and a house holding the before plan's room, added as
    /// "Made-up Living", with the made-up sample layouts.
    private func setUp() throws -> (directory: URL, house: House, slug: String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var synthesize = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-rect", "--output",
            directory.appending(path: "before").path, "--after", directory.appending(path: "after").path,
            "--fixtures", fixtures.path,
        ])
        try synthesize.run()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let record = try library.create(
            from: directory.appending(path: "before"), at: Date(timeIntervalSince1970: 1_790_000_000))
        let added = try library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom)
        let store = try house.store(forRoom: added.slug)
        for (name, layout) in SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room()) {
            try store.addVariant(named: name, layout: layout)
        }
        return (directory, house, added.slug)
    }

    /// Every file under `url`, by path, with its bytes.
    private func snapshot(_ url: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        let enumerator = try #require(FileManager.default.enumerator(atPath: url.path))
        while let path = enumerator.nextObject() as? String {
            let file = url.appending(path: path)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue
            else { continue }
            files[path] = try Data(contentsOf: file)
        }
        return files
    }

    private func command(_ directory: URL, _ extra: [String], plan: String = "after") throws -> ParsableCommand {
        try AtelierCommand.parseAsRoot(
            [
                "capture", "magicplan", directory.appending(path: plan).path, "--update", "--house",
                directory.appending(path: "house").path,
            ] + extra)
    }

    @Test func aDryRunPrintsTheReviewAndWritesNothing() throws {
        let (directory, house, _) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(house.url)
        var run = try command(directory, ["--dry-run"])
        try run.run()
        #expect(try snapshot(house.url) == earlier)
    }

    @Test func anUpdateReplacesTheRoomAndAddsTheRepairedVariant() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var run = try command(directory, [])
        try run.run()
        let store = try house.store(forRoom: slug)
        let room = try store.room()
        #expect(room.walls.count == 6 && room.fixedFeatures.isEmpty)
        #expect(try store.manifest().variants.map(\.name).contains("reading-corner-updated"))
        #expect(try store.history().last?.roomUpdate != nil)
        #expect(try PieceCatalog(house: house).pieces().count == 2)
        let records = ImportLibrary(house: house).records().records
        #expect(records.count == 2 && records.contains { $0.rooms.first?.status == .updated(slug: slug) })
    }

    @Test func acceptFeaturesBringsInTheFixedObjects() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var run = try command(directory, ["--accept-features"])
        try run.run()
        #expect(try house.store(forRoom: slug).room().fixedFeatures.map(\.kind) == [.fireplace, .radiator])
    }

    /// The lines a run prints of its reviews.
    private final class Lines: Sendable {
        private let lines = Mutex<[String]>([])
        var all: [String] { lines.withLock { $0 } }
        func add(_ line: String) { lines.withLock { $0.append(line) } }
    }

    private func printed(_ directory: URL, _ extra: [String]) throws -> [String] {
        let lines = Lines()
        var run = try command(directory, extra)
        try CaptureCommand.Magicplan.$output.withValue(lines.add) { try run.run() }
        return lines.all
    }

    @Test func whatIsGoneFromThePlanIsRemovedOnlyWithAcceptFeatures() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pair = try SyntheticMagicPlanUpdate.pair(
            of: try FixtureCatalog(root: fixtures).room("living-rect").validated(), cabinets: true)
        try pair.before.write(to: directory.appending(path: "before"))
        try pair.after.write(to: directory.appending(path: "after"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let record = try library.create(
            from: directory.appending(path: "before"), at: Date(timeIntervalSince1970: 1_790_000_000))
        let gone = SyntheticMagicPlanUpdate.CabinetUID.gone
        let slug = try library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom, features: [gone]
        ).slug
        let store = try house.store(forRoom: slug)
        let left = "baseCabinet-1: no longer in the plan, left in the room"
        let hint = "  Run again with --accept-features to remove baseCabinet-1."

        let earlier = try snapshot(house.url)
        var lines = try printed(directory, ["--dry-run"])
        #expect(lines.contains { $0.hasSuffix(left) } && lines.last == hint, "\(lines)")
        lines = try printed(directory, ["--dry-run", "--accept-features"])
        #expect(lines.contains { $0.hasSuffix("baseCabinet-1: no longer in the plan, removed") }, "\(lines)")
        #expect(lines.last == "  Would remove baseCabinet-1." && !lines.contains(hint))
        #expect(try snapshot(house.url) == earlier)

        lines = try printed(directory, [])
        #expect(lines.contains { $0.hasSuffix(left) } && lines.last == hint, "\(lines)")
        // It keeps its uid, so a later run can still take it out.
        #expect(try store.room().fixedFeatures.map(\.sourceUID) == [gone])
        lines = try printed(directory, ["--accept-features"])
        #expect(!lines.contains(hint) && !lines.contains { $0.contains("Would remove") })
        #expect(try store.room().fixedFeature("baseCabinet-1") == nil)
    }

    @Test func nothingToUpdateExitsZero() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The before plan again matches the room, which then changes nothing that needs saving; a plan of another
        // room matches nothing.
        var other = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "bedroom-rect", "--output",
            directory.appending(path: "other").path, "--fixtures", fixtures.path,
        ])
        try other.run()
        let earlier = try snapshot(try house.store(forRoom: slug).url)
        var run = try command(directory, [], plan: "other")
        try run.run()
        #expect(try snapshot(try house.store(forRoom: slug).url) == earlier)
    }

    @Test func aRefusedUpdateExitsOne() throws {
        let (directory, _, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        // The made-up laundry's window rises above its ceiling, so it cannot update a room until fixed.
        var traps = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-rect", "--traps", "--output",
            directory.appending(path: "traps").path, "--fixtures", fixtures.path,
        ])
        try traps.run()
        var refused = try command(directory, ["--room", slug, "--found", "Made-up Laundry"], plan: "traps")
        #expect(throws: ExitCode.failure) { try refused.run() }
        var missingHouse = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.appending(path: "after").path, "--update", "--house",
            directory.appending(path: "no-house").path,
        ])
        #expect(throws: ExitCode.failure) { try missingHouse.run() }
    }

    @Test func aDryRunAfterAnUpdateWritesNothing() throws {
        let (directory, house, _) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var run = try command(directory, [])
        try run.run()
        let earlier = try snapshot(house.url)
        // The same plan again matches the updated room by its uid; a dry run reviews it and writes nothing.
        var dry = try command(directory, ["--dry-run"])
        try dry.run()
        #expect(try snapshot(house.url) == earlier)
    }

    @Test func roomAndFoundUpdateARoomNothingMatches() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Forget the room's uid and its import record, so no rule matches it.
        let store = try house.store(forRoom: slug)
        var room = try store.room()
        room.sourceUID = nil
        room.schemaVersion = room.lowestSchemaVersion
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        try FileManager.default.removeItem(at: house.url.appending(path: "imports"))
        var unmatched = try command(directory, ["--dry-run", "--room", slug])
        #expect(throws: ExitCode(2)) { try unmatched.run() }
        var chosen = try command(directory, ["--room", slug, "--found", "Made-up Living"])
        try chosen.run()
        #expect(try store.room().sourceUID == SyntheticMagicPlanUpdate.roomUID)
    }

    @Test(arguments: [
        ["--update"], ["--house", "/nonexistent"], ["--update", "--house", "/x", "--output", "/y"],
        ["--accept-features"], ["--output", "/y", "--dry-run"],
        ["--update", "--house", "/x", "--found", "Made-up Living"], [], ["--output", "/y", "--take-magicplan"],
        ["--output", "/y", "--accept-name-matches"],
    ])
    func usageErrors(arguments: [String]) {
        #expect(throws: (any Error).self) {
            _ = try AtelierCommand.parseAsRoot(["capture", "magicplan", "/nonexistent/plan.xml"] + arguments)
        }
    }

    @Test func anUnknownRoomIsAUsageError() throws {
        let (directory, _, _) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        var run = try command(directory, ["--dry-run", "--room", "no-such-room"])
        #expect(throws: ExitCode(2)) { try run.run() }
    }

    // MARK: The review's fixes (decisions 1052 and 1058)

    /// Clears the house room's uid, as for a room added before rooms carried one, so only rule 2 matches it.
    private func forgetUID(_ house: House, _ slug: String) throws {
        let store = try house.store(forRoom: slug)
        var room = try store.room()
        room.sourceUID = nil
        room.schemaVersion = room.lowestSchemaVersion
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
    }

    @Test func aMatchByNameIsSkippedUnlessNamedOrAccepted() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        try forgetUID(house, slug)
        let store = try house.store(forRoom: slug)
        var skipped = try command(directory, [])
        try skipped.run()
        #expect(try store.room().sourceUID == nil)
        var accepted = try command(directory, ["--accept-name-matches"])
        try accepted.run()
        #expect(try store.room().sourceUID == SyntheticMagicPlanUpdate.roomUID)
    }

    @Test func roomNamesAMatchByName() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        try forgetUID(house, slug)
        var named = try command(directory, ["--room", slug])
        try named.run()
        #expect(try house.store(forRoom: slug).room().sourceUID == SyntheticMagicPlanUpdate.roomUID)
    }

    @Test func conflictsKeepYoursUnlessTakeMagicplan() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try house.store(forRoom: slug)
        let earlier = try store.room().ceilingHeight
        var kept = try command(directory, [])
        try kept.run()
        #expect(abs(try store.room().ceilingHeight - earlier) < 1e-9)

        let (otherDirectory, otherHouse, otherSlug) = try setUp()
        defer { try? FileManager.default.removeItem(at: otherDirectory) }
        var taken = try command(otherDirectory, ["--take-magicplan"])
        try taken.run()
        #expect(abs(try otherHouse.store(forRoom: otherSlug).room().ceilingHeight - earlier - 0.05) < 1e-9)
    }
}
