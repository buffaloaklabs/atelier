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

    /// `--accept-features` brings back no cabinet the owner removed, leaves one they changed as it is, and with a line of
    /// the history it cannot read brings in no new one at all (decisions 1726 to 1728).
    @Test func acceptFeaturesLeavesWhatWasChangedByHand() throws {
        typealias UID = SyntheticMagicPlanUpdate.CabinetUID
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
        let slug = try library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom, features: [UID.kept, UID.moved, UID.gone]
        ).slug
        let store = try house.store(forRoom: slug)
        var changed = try ["baseCabinet-2", "baseCabinet-3"].map { try #require(try store.room().fixedFeature($0)) }
        for index in changed.indices { changed[index].height = 0.95 }
        for answer in [
            RoomAnswer.setFixedFeatures(changed),
            .removeFixedFeatures(featureIDs: ["baseCabinet-1"], sourceUIDs: ["baseCabinet-1": UID.kept]),
        ] {
            let room = try store.room()
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
        }

        var lines = try printed(directory, ["--dry-run", "--accept-features"])
        #expect(lines.contains { $0.hasSuffix("not brought in; you removed this one") }, "\(lines)")
        let left = "baseCabinet-3: no longer in the plan, left in the room; you set it yourself"
        #expect(lines.contains { $0.hasSuffix(left) })
        #expect(!lines.contains { $0.contains("Would remove") })
        let hint =
            "  Kept baseCabinet-2 as you set it. Run again with --accept-features and --take-magicplan to take "
            + "MagicPlan's."
        #expect(lines.contains(hint), "\(lines)")
        #expect(lines.contains { $0.contains("+ Base cabinet as baseCabinet-4") })
        lines = try printed(directory, ["--dry-run", "--accept-features", "--take-magicplan"])
        #expect(lines.contains { $0.contains("baseCabinet-2 (Base cabinet) moved 3′ 3") } && !lines.contains(hint))

        let file = store.url.appending(path: "history.jsonl")
        let newer = "{\"schemaVersion\":\(HistoryEntry.currentSchemaVersion + 1)}\n"
        try (try Data(contentsOf: file) + Data(newer.utf8)).write(to: file)
        lines = try printed(directory, ["--accept-features"])
        #expect(
            lines.contains {
                $0.hasSuffix("; you may have removed this one: part of the room's history cannot be read")
            }, "\(lines)")
        #expect(try store.room().fixedFeatures.map(\.id) == ["baseCabinet-2", "baseCabinet-3"])
        #expect(try store.room().fixedFeatures.map(\.height) == [0.95, 0.95])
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

    // MARK: The floor (decision 1388)

    private func setFloor(_ floor: SurfaceFinish?, _ store: ProjectStore) throws {
        let room = try store.room()
        let answer = RoomAnswer.surfaces(floor.map { RoomSurfaces(floor: $0) })
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
    }

    private let slate = SurfaceFinish(kind: .tile, name: "Made-up Slate", source: .lab)

    /// MagicPlan's own floor follows the plan, and a dry run says so and writes nothing.
    @Test func magicPlansFloorFollowsThePlan() throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try house.store(forRoom: slug)
        let change = "  Finishes  floor: from tile, MagicPlan's 'Tile', to wood, MagicPlan's 'Hardwood'"
        let earlier = try snapshot(house.url)
        #expect(try printed(directory, ["--dry-run"]).contains(change))
        #expect(try snapshot(house.url) == earlier)
        #expect(try printed(directory, []).contains(change))
        #expect(try store.room().surfaces?.floor == MagicPlanFloorTypes.finish(for: "Hardwood"))
    }

    @Test(arguments: [false, true]) func yourFloorStaysUnlessTakeMagicplan(takes: Bool) throws {
        let (directory, house, slug) = try setUp()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try house.store(forRoom: slug)
        try setFloor(slate, store)
        let flags = takes ? ["--take-magicplan"] : []
        let floors = "floor: yours tile, Made-up Slate; MagicPlan's wood ('Hardwood')"
        let expected = [
            "  Finishes  \(floors) (\(takes ? "MagicPlan's" : "yours") kept)",
            takes
                ? "  Kept MagicPlan's for the \(floors)"
                : "  Kept yours for the \(floors) (--take-magicplan takes MagicPlan's)",
        ]
        let earlier = try snapshot(house.url)
        let dry = try printed(directory, ["--dry-run"] + flags)
        #expect(expected.allSatisfy(dry.contains), "\(dry)")
        #expect(try snapshot(house.url) == earlier)
        let lines = try printed(directory, flags)
        #expect(expected.allSatisfy(lines.contains), "\(lines)")
        #expect(try store.room().surfaces?.floor == (takes ? MagicPlanFloorTypes.finish(for: "Hardwood") : slate))
        // The same plan again says nothing of it.
        #expect(!(try printed(directory, flags)).contains { $0.contains("Made-up Slate; ") })
    }

    // MARK: Closets (decision 1464)

    /// A made-up suite's before and after plans, the after one changed by `change`, and a house holding the suite with
    /// its three closets, changed by `edit`, with the layouts named.
    private func setUpSuite(
        layouts: [String] = ["good"], edit: (inout Room) throws -> Void = { _ in },
        change: (inout SyntheticMagicPlanExport) -> Void = { _ in }
    ) throws -> (directory: URL, store: ProjectStore) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var pair = SyntheticMagicPlanUpdate.closetPair()
        change(&pair.after)
        try pair.before.write(to: directory.appending(path: "before"))
        try pair.after.write(to: directory.appending(path: "after"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let record = try library.create(
            from: directory.appending(path: "before"), at: Date(timeIntervalSince1970: 1_790_000_000))
        let slug = try library.add(0, of: record.id, name: "Made-up Suite", ceilingHeight: 2.5, roomType: .bedroom).slug
        let store = try house.store(forRoom: slug)
        for (name, layout) in SyntheticMagicPlanUpdate.closetLayouts(for: try store.room())
        where layouts.contains(name) {
            try store.addVariant(named: name, layout: layout)
        }
        var room = try store.room()
        try edit(&room)
        room.schemaVersion = room.lowestSchemaVersion
        try ContractCoding.encoder.encode(try room.validated()).write(to: store.url.appending(path: "room.json"))
        return (directory, store)
    }

    /// What a run that refuses a room prints of its reviews and as errors.
    private func refused(_ directory: URL, _ extra: [String]) throws -> (lines: [String], errors: [String]) {
        let (lines, errors) = (Lines(), Lines())
        var run = try command(directory, extra)
        #expect(throws: ExitCode.failure) {
            try CaptureCommand.Magicplan.$output.withValue(lines.add) {
                try CaptureCommand.Magicplan.$errorOutput.withValue(errors.add) { try run.run() }
            }
        }
        return (lines.all, errors.all)
    }

    /// The same of a dry run, which refuses nothing.
    private func wouldRefuse(_ directory: URL, _ extra: [String]) throws -> [String] {
        let errors = Lines()
        try CaptureCommand.Magicplan.$errorOutput.withValue(errors.add) {
            _ = try printed(directory, extra + ["--dry-run"])
        }
        return errors.all
    }

    private static let reviewInTheApp =
        "  This command does not remove such a closet; review the update in Drawing Room."

    private func names(_ store: ProjectStore) throws -> [String?] { (try store.room().closets ?? []).map(\.name) }

    /// How deep the walk-in of the suite is, and its ceiling.
    private func walkIn(_ store: ProjectStore) throws -> (depth: Double, ceiling: Double) {
        let closet = try #require(try store.room().closets?.first { $0.name == "Made-up Walk-in" })
        let zs = closet.outline.map(\.z)
        return ((zs.max() ?? 0) - (zs.min() ?? 0), closet.ceilingHeight)
    }

    /// Makes the closet named `name` `depth` meters deep, as the owner would.
    private func reshape(_ name: String = "Made-up Walk-in", of room: inout Room, depth: Double) throws {
        var closet = try #require(room.closets?.first { $0.name == name })
        let near = closet.outline.map(\.z).max() ?? 0
        closet.outline = closet.outline.map { $0.z < near - 0.01 ? Vec2(x: $0.x, z: near - depth) : $0 }
        room = try room.answering(.setCloset(closet))
    }

    private static let three = ["Made-up Linen Closet", "Made-up Walk-in", "Made-up Coat Closet"]
    private static let closetHint =
        "  Run again with --accept-closets to add Made-up Pantry and remove Made-up Coat Closet."

    /// MagicPlan's change to a shape the owner never touched is taken all the same.
    @Test func anUpdateLeavesNewAndGoneClosetsWithoutTheFlag() throws {
        let (directory, store) = try setUpSuite()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = try printed(directory, [])
        #expect(try names(store) == Self.three)
        #expect(abs(try walkIn(store).depth - 2.0) < 1e-4)
        #expect(lines.last == Self.closetHint, "\(lines)")
        #expect(!lines.contains { $0.contains("Kept ") })
        #expect(lines.contains { $0.contains("Made-up Pantry") && $0.hasSuffix(": not chosen") }, "\(lines)")

        // A later run without the flag still names both, though the plan before it had the pantry.
        let again = try printed(directory, [])
        #expect(try names(store) == Self.three)
        #expect(again.last == Self.closetHint, "\(again)")
        #expect(again.contains { $0.hasSuffix(": not chosen; an earlier plan had it and this room does not") })

        // The flag does what the hint said.
        let taken = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == ["Made-up Linen Closet", "Made-up Walk-in", "Made-up Pantry"])
        #expect(taken.contains { $0.contains("Made-up Pantry") && $0.contains("will be added as ") }, "\(taken)")
        #expect(!taken.contains { $0.contains("not chosen") || $0.contains("Run again") }, "\(taken)")

        // Nothing is left to add.
        let closets = try store.room().closets
        let last = try printed(directory, ["--accept-closets"])
        #expect(try store.room().closets == closets)
        #expect(
            last.contains { $0.hasSuffix("unchanged: Made-up Linen Closet, Made-up Walk-in and Made-up Pantry") },
            "\(last)")
        #expect(!last.contains { $0.contains("will be added") || $0.contains("Run again") }, "\(last)")
    }

    /// A closet added to the house as a room of its own stays one, and the hint does not name it.
    @Test func acceptClosetsLeavesARoomOfItsOwn() throws {
        let (directory, store) = try setUpSuite()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try printed(directory, [])
        let library = ImportLibrary(house: try House.open(at: directory.appending(path: "house")))
        let record = try #require(
            library.records().records.first { $0.rooms.contains { $0.name == "Made-up Pantry" } })
        let index = try #require(record.rooms.firstIndex { $0.name == "Made-up Pantry" })
        _ = try library.add(index, of: record.id, name: "Made-up Pantry", ceilingHeight: 2.4, roomType: .other)
        let left = try printed(directory, ["--dry-run"])
        #expect(
            left.filter { $0.contains("Run again") }
                == ["  Run again with --accept-closets to remove Made-up Coat Closet."], "\(left)")
        let lines = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == ["Made-up Linen Closet", "Made-up Walk-in"])
        #expect(
            lines.contains { $0.hasSuffix("it is a room of its own in the house, Made-up Pantry") }, "\(lines)")
        #expect(!lines.contains { $0.contains("Run again") }, "\(lines)")
    }

    @Test func acceptClosetsAddsAndRemoves() throws {
        let (directory, store) = try setUpSuite()
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == ["Made-up Linen Closet", "Made-up Walk-in", "Made-up Pantry"])
        #expect(try store.room().closets?.last?.id == "closet-4")
        #expect(lines.contains { $0.contains("Made-up Pantry") && $0.hasSuffix("will be added as closet-4") })
        #expect(
            lines.contains {
                $0.hasSuffix("Made-up Coat Closet is gone from the plan: will be removed; its door stays")
            }
        )
        #expect(!lines.contains { $0.contains("Run again") }, "\(lines)")
    }

    @Test func acceptClosetsKeepsAClosetWithFurniture() throws {
        let (directory, store) = try setUpSuite(layouts: ["good", "coats"])
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == Self.three + ["Made-up Pantry"])
        #expect(
            lines.contains {
                $0.hasSuffix("Made-up Coat Closet is gone from the plan: kept; bookshelf-1 stands in it in coats")
            }, "\(lines)")
    }

    @Test func acceptClosetsKeepsAClosetALayoutMayUse() throws {
        let (directory, store) = try setUpSuite(layouts: ["good", "coats"])
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("made-up damage".utf8).write(to: store.url.appending(path: "designs/coats.json"))
        let lines = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == Self.three + ["Made-up Pantry"])
        #expect(
            lines.contains {
                $0.hasSuffix("Made-up Coat Closet is gone from the plan: kept; the layout coats cannot be read")
            }, "\(lines)")
    }

    @Test func acceptClosetsKeepsAClosetTheOwnerReshaped() throws {
        let (directory, store) = try setUpSuite(edit: {
            try self.reshape("Made-up Coat Closet", of: &$0, depth: 0.63)
        })
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = try printed(directory, ["--accept-closets"])
        #expect(try names(store) == Self.three + ["Made-up Pantry"])
        #expect(
            lines.contains {
                $0.hasSuffix("Made-up Coat Closet is gone from the plan: kept; its shape may be yours")
            }, "\(lines)")
    }

    @Test func aConflictingClosetStaysYoursUnlessTakeMagicplan() throws {
        for takes in [false, true] {
            let (directory, store) = try setUpSuite(
                edit: { room in
                    try self.reshape(of: &room, depth: 1.8)
                    room.closets?[1].ceilingHeight = 2.3
                }, change: { $0.floors[0].rooms[2].ceilingHeight = 2.4 })
            defer { try? FileManager.default.removeItem(at: directory) }
            let lines = try printed(directory, takes ? ["--take-magicplan"] : [])
            let walkIn = try walkIn(store)
            #expect(abs(walkIn.depth - (takes ? 2.0 : 1.8)) < 1e-4)
            #expect(abs(walkIn.ceiling - (takes ? 2.4 : 2.3)) < 1e-9)
            #expect(try names(store) == Self.three)
            let kept = lines.filter { $0.hasPrefix("  Kept ") }
            let hint = takes ? "" : " (--take-magicplan takes MagicPlan's)"
            let whose = takes ? "MagicPlan's" : "yours"
            #expect(
                kept == [
                    "  Kept \(whose) for Made-up Walk-in's ceiling: yours 7′ 6½″, MagicPlan's 7′ 10½″\(hint)",
                    "  Kept \(whose) for Made-up Walk-in's shape: yours 8′ 6½″ × 5′ 11″, MagicPlan's 8′ 6½″ × 6′ 6½″"
                        + hint,
                ], "\(kept)")
        }
    }

    /// The real run applies what the dry run says, whatever is accepted, and the dry run writes nothing.
    @Test(arguments: [[], ["--accept-closets"], ["--take-magicplan"], ["--accept-closets", "--take-magicplan"]])
    func aDryRunSaysWhatClosetsItWouldChange(flags: [String]) throws {
        let (directory, store) = try setUpSuite(edit: { try self.reshape(of: &$0, depth: 1.8) })
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = directory.appending(path: "house")
        let earlier = try snapshot(house)
        let dry = try printed(directory, flags + ["--dry-run"])
        #expect(try snapshot(house) == earlier)
        #expect(dry.contains(Self.closetHint) == !flags.contains("--accept-closets"), "\(dry)")

        let real = try printed(directory, flags)
        #expect(dry == real)
        #expect(
            try names(store)
                == (flags.contains("--accept-closets") ? Self.three.dropLast() + ["Made-up Pantry"] : Self.three))
        #expect(abs(try walkIn(store).depth - (flags.contains("--take-magicplan") ? 2.0 : 1.8)) < 1e-4)
    }

    /// The owner drew the coat closet and its door is gone: its removal is a choice the command does not make. The other
    /// room of the plan is updated.
    @Test(arguments: [["--accept-closets"], ["--accept-closets", "--take-magicplan"]])
    func aBlockedClosetRefusesTheRoom(flags: [String]) throws {
        let living = try SyntheticMagicPlanUpdate.pair(
            of: try FixtureCatalog(root: fixtures).room("living-rect").validated())
        let (directory, store) = try setUpSuite(
            edit: { room in
                room.closets?[2].sourceUID = nil
                room.closets?[2].origin = .annotated
            },
            change: { plan in
                plan.floors[0].rooms[0].items.remove(at: 3)
                plan.floors += living.after.floors
            })
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.open(at: directory.appending(path: "house"))
        let library = ImportLibrary(house: house)
        try living.before.write(to: directory.appending(path: "living"))
        let record = try library.create(
            from: directory.appending(path: "living"), at: Date(timeIntervalSince1970: 1_790_000_100))
        let other = try library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom
        ).slug

        let earlier = try snapshot(store.url)
        let dry = try wouldRefuse(directory, flags)
        let (lines, errors) = try refused(directory, flags)
        #expect(try snapshot(store.url) == earlier)
        let blocked = "Made-up Coat Closet, which is yours, has no place in the updated room"
        #expect(lines.contains { $0.contains(blocked) }, "\(lines)")
        // Nothing of MagicPlan's would help, so its flag is not named.
        #expect(errors.count == 2 && errors[0].hasPrefix("  Not updated: \(blocked)"), "\(errors)")
        #expect(errors.last == Self.reviewInTheApp)
        #expect(dry.count == 2 && dry[0].hasPrefix("  An update would refuse this room: \(blocked)"), "\(dry)")
        #expect(try house.store(forRoom: other).room().walls.count == 6)
    }

    /// The walk-in's door was low and so is the ceiling the owner measured; the plan has a taller door elsewhere on its
    /// wall. The owner's ceiling leaves the closet no place, so the room is refused, and MagicPlan's gives it one.
    @Test func aCeilingThatCostsAClosetItsPlaceRefusesTheRoom() throws {
        let (directory, store) = try setUpSuite(
            edit: { room in
                let door = try #require(room.closets?[1].openingIDs.first)
                let index = try #require(room.openings.firstIndex { $0.id == door })
                room.openings[index].height = 1.9
                room.closets?[1].ceilingHeight = 1.95
            },
            change: { plan in
                plan.floors[0].rooms[0].items[2].uid = "a17e1022.00001022"
                plan.floors[0].rooms[0].items[2].u = 2.6 / 8
                plan.floors[0].rooms[2].items[0].u = 2.0 / 2.6
            })
        defer { try? FileManager.default.removeItem(at: directory) }
        let earlier = try snapshot(store.url)
        let dry = try wouldRefuse(directory, ["--accept-closets"])
        let (lines, errors) = try refused(directory, ["--accept-closets"])
        #expect(try snapshot(store.url) == earlier)
        let hint = "  --take-magicplan takes MagicPlan's value where yours is kept, which may let this room update."
        #expect(errors.count == 3 && Array(errors.suffix(2)) == [Self.reviewInTheApp, hint], "\(errors)")
        #expect(errors.first?.hasPrefix("  Not updated: Made-up Walk-in, whose ceiling may be yours,") == true)
        #expect(dry.first?.hasPrefix("  An update would refuse this room: Made-up Walk-in, ") == true, "\(dry)")
        #expect(dry.dropFirst() == errors.dropFirst())
        #expect(
            lines.contains {
                $0.contains("Made-up Walk-in, whose ceiling may be yours, has no place in the updated room")
                    && $0.hasSuffix("Remove it or take MagicPlan's ceiling to update the room.")
            }, "\(lines)")
        #expect(
            lines.contains(
                "  Kept neither for Made-up Walk-in's ceiling: yours 6′ 5″, MagicPlan's 8′ 2½″ "
                    + "(--take-magicplan takes MagicPlan's)"), "\(lines)")

        _ = try printed(directory, ["--take-magicplan"])
        #expect(try names(store) == Self.three)
        let taken = try walkIn(store)
        #expect(abs(taken.ceiling - 2.5) < 1e-9 && abs(taken.depth - 2.0) < 1e-4)
    }

    /// The linen closet is as MagicPlan had it and the plan has neither it nor its door: it goes, and is named, with no
    /// flag.
    @Test func aClosetWithNoPlaceAndNothingOfYoursIsRemovedAndNamed() throws {
        let (directory, store) = try setUpSuite(change: { plan in
            plan.floors[0].rooms[0].items.remove(at: 1)
            plan.floors[0].rooms.remove(at: 1)
        })
        defer { try? FileManager.default.removeItem(at: directory) }
        let lines = try printed(directory, [])
        #expect(try names(store) == Array(Self.three.dropFirst()))
        #expect(
            lines.contains { $0.contains("Made-up Linen Closet is gone from the plan and will be removed: ") },
            "\(lines)")
    }
}
