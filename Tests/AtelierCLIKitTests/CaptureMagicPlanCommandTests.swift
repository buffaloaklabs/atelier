import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Testing

@testable import AtelierCLIKit

/// `atelier capture magicplan` and `atelier capture synthesize-magicplan` (decision 359), on made-up plans only.
@Suite(.serialized)
struct CaptureMagicPlanCommandTests {
    /// The rooms with no fixed object read from their plan.
    private static func bare(_ rooms: [MagicPlanImport.Found]) -> CaptureCommand.Magicplan.FeaturesInRooms {
        .init(rooms, readings: FeatureReading.read(planXML: Data(), rooms: rooms), accepting: false)
    }

    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func synthesize(into folder: URL, traps: Bool = false) throws {
        var command = try AtelierCommand.parseAsRoot(
            [
                "capture", "synthesize-magicplan", "--room", "living-rect", "--room", "bedroom-rect", "--output",
                folder.path, "--fixtures", fixtures.path,
            ] + (traps ? ["--traps"] : []))
        try command.run()
    }

    @Test func aMadeUpPlanImports() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan)
        #expect(FileManager.default.fileExists(atPath: plan.appending(path: "plan.xml").path))
        let output = directory.appending(path: "rooms")
        let command = try #require(
            try AtelierCommand.parseAsRoot(["capture", "magicplan", plan.path, "--output", output.path, "--log"])
                as? CaptureCommand.Magicplan)
        try command.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: output.path).sorted()
        #expect(files == ["bedroom.log.json", "bedroom.room.json", "living-room.log.json", "living-room.room.json"])
        let room = try ContractCoding.decoder.decode(
            Room.self, from: Data(contentsOf: output.appending(path: "living-room.room.json")))
        #expect(room.provenance.source == .magicPlan)
        #expect(room.opening("door-1")?.swing == nil)
    }

    @Test func itPrintsGapsProposalsAndUnconfirmedValues() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        let result = try MagicPlanImporterForTests.run(directory)
        let lines = result.flatMap { CaptureCommand.Magicplan.lines($0, stem: $0.extracted.room.id) }
        let text = lines.joined(separator: "\n")
        #expect(text.contains("Still to supply by hand:"))
        #expect(text.contains("door-1: say whether it is a door or a closet door"))
        #expect(text.contains("Proposed by MagicPlan: door-1 hinged, hinge on the right, opens into the room"))
        #expect(text.contains("Unconfirmed (MagicPlan never had a value; measure it):"))
        #expect(text.contains("ceiling height 8′ 2½″"))  // the hall's, its floor's 2.5 m
        #expect(text.contains("window-1 sill 3′ 3½″"))  // the laundry's window, on MagicPlan's 1.0 m default
    }

    @Test func aRoomThatDoesNotValidateIsReportedAndNotWritten() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan, traps: true)
        let output = directory.appending(path: "rooms")
        var command = try AtelierCommand.parseAsRoot(["capture", "magicplan", plan.path, "--output", output.path])
        try command.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: output.path)
        #expect(files.contains("made-up-hall.room.json"))
        #expect(!files.contains("made-up-laundry.room.json"))
        let laundry = try #require(
            try MagicPlanImporterForTests.run(plan).first { $0.extracted.room.name == "Made-up Laundry" })
        let text = CaptureCommand.Magicplan.lines(laundry, stem: "made-up-laundry").joined(separator: "\n")
        #expect(text.contains("Does not validate, so it is not written"))
    }

    @Test func anUnknownFloorIsAUsageError() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        var command = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "out").path, "--floor",
            "No Such Floor",
        ])
        #expect(throws: ExitCode(2)) { try command.run() }
        var floor = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "one").path, "--floor",
            "Made-up Upstairs",
        ])
        try floor.run()
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.appending(path: "one").path)
        #expect(files == ["made-up-bedroom.room.json"])
    }

    @Test func anEmptyFolderFails() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", directory.path, "--output", directory.appending(path: "out").path,
        ])
        #expect(throws: ExitCode.failure) { try command.run() }
    }

    // MARK: --after (decision 1048)

    @Test func afterWritesBothPlans() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-rect", "--output",
            directory.appending(path: "before").path,
            "--after", directory.appending(path: "after").path, "--fixtures", fixtures.path,
        ])
        try command.run()
        let before = try MagicPlanImporterForTests.run(directory.appending(path: "before"))
        let after = try MagicPlanImporterForTests.run(directory.appending(path: "after"))
        #expect(before.count == 1 && after.count == 1)
        #expect(before[0].extracted.room.sourceUID == after[0].extracted.room.sourceUID)
        #expect(before[0].extracted.room.outline.count == 4 && after[0].extracted.room.outline.count == 6)
    }

    @Test(arguments: [
        ["--room", "living-rect", "--room", "bedroom-rect"], ["--room", "living-rect", "--traps"],
    ])
    func afterTakesOneRoomWithoutTraps(arguments: [String]) throws {
        #expect(throws: (any Error).self) {
            _ = try AtelierCommand.parseAsRoot(
                ["capture", "synthesize-magicplan"] + arguments + [
                    "--output", "/nonexistent/a", "--after", "/nonexistent/b",
                ])
        }
    }

    @Test func afterRefusesAnotherShape() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-l-shaped", "--output",
            directory.appending(path: "a").path,
            "--after", directory.appending(path: "b").path, "--fixtures", fixtures.path,
        ])
        #expect(throws: ExitCode(2)) { try command.run() }
    }

    // MARK: Closets (decision 1325)

    /// Every line the command prints for the rooms of the plan in `folder`.
    private func printed(_ folder: URL) throws -> [String] {
        try MagicPlanImporterForTests.run(folder).flatMap {
            CaptureCommand.Magicplan.lines($0, stem: $0.extracted.room.id)
        }
    }

    /// The room files written from `plan` into `output`, by name.
    private func roomFiles(_ plan: URL, into output: URL, _ extra: [String] = []) throws -> [String: Room] {
        var command = try AtelierCommand.parseAsRoot(
            ["capture", "magicplan", plan.path, "--output", output.path] + extra)
        try command.run()
        var rooms: [String: Room] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: output.path) where name.hasSuffix(".room.json")
        {
            rooms[name] = try ContractCoding.decoder.decode(
                Room.self, from: Data(contentsOf: output.appending(path: name)))
        }
        return rooms
    }

    @Test func theImportPrintsEachRoomsClosets() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        let lines = try printed(directory)
        let hall = try #require(lines.firstIndex { $0.hasPrefix("Made-up Hall (") })
        let closet = try #require(lines.firstIndex { $0.hasPrefix("Closet (") })
        let rows = lines.indices.filter { lines[$0].hasPrefix("  Closet · ") }
        #expect(rows.count == 1 && hall < rows[0] && rows[0] < closet)
        let doors = try #require(
            try MagicPlanImporterForTests.run(directory).first { $0.extracted.room.name == "Made-up Hall" }
        ).adjoining[0].closet.openingIDs
        #expect(lines[rows[0]] == "  Closet · 9′ 10″ × 6′ 6½″ · through \(doors.joined(separator: ", "))")
        #expect(!lines.contains("  " + ClosetText.unconnectedNote))
    }

    @Test func aClosetNoDoorLeadsToIsNotedOnce() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // A closet standing 3 m from the living room.
        var export = SyntheticMagicPlanExport.row(of: [
            try FixtureCatalog(root: fixtures).room("living-rect").validated()
        ])
        export.floors[0].rooms.append(
            .init(
                type: "Closet", label: "Made-up Closet", origin: Vec2(x: 20, z: 0),
                points: [Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), Vec2(x: 2, z: 1), Vec2(x: 0, z: 1)], ceilingHeight: 2.4,
                items: []))
        try export.write(to: directory)
        let lines = try printed(directory)
        #expect(lines.filter { $0.contains(ClosetText.unconnectedNote) } == ["  " + ClosetText.unconnectedNote])
        // With no room to go into, it keeps its own file.
        let files = try roomFiles(directory, into: directory.appending(path: "rooms"), ["--attach-closets"])
        #expect(files["made-up-closet.room.json"] != nil && files.count == 2)
    }

    @Test func attachClosetsWritesTheClosetInsideItsRoom() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        try synthesize(into: plan, traps: true)
        let without = try roomFiles(plan, into: directory.appending(path: "without"))
        let with = try roomFiles(plan, into: directory.appending(path: "with"), ["--attach-closets", "--log"])
        #expect(without["made-up-hall.room.json"]?.closets == nil && without["closet.room.json"] != nil)
        let hall = try #require(with["made-up-hall.room.json"])
        #expect(hall.closets?.map(\.id) == ["closet-1"] && hall.schemaVersion == 10)
        #expect(Set(without.keys).subtracting(with.keys) == ["closet.room.json"])
        #expect(
            !FileManager.default.fileExists(atPath: directory.appending(path: "with/closet.log.json").path))
        // Every other room is written as before, but for the time each run read the plan.
        func bytes(_ room: Room) throws -> Data {
            var room = room
            room.provenance.capturedAt = Date(timeIntervalSince1970: 1_790_000_000)
            return try ContractCoding.encoder.encode(room)
        }
        for (name, room) in with where name != "made-up-hall.room.json" {
            #expect(try bytes(room) == bytes(try #require(without[name])), "\(name)")
        }
    }

    @Test func aClosetInsideItsRoomSaysWhose() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        let rooms = try MagicPlanImporterForTests.run(directory)
        let inside = CaptureCommand.Magicplan.ClosetsInRooms(Self.bare(rooms))
        let closet = try #require(rooms.firstIndex { $0.extracted.room.name == "Closet" })
        #expect(inside.parents == [closet: ["Made-up Hall"]] && inside.refusals.isEmpty)
        let lines = CaptureCommand.Magicplan.lines(
            rooms[closet], stem: "closet", insideRooms: inside.parents[closet])
        #expect(lines.contains("  Closet of Made-up Hall") && !lines.contains { $0.contains("closet.room.json") })
    }

    @Test func aClosetARoomCannotTakeKeepsItsFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        var rooms = try MagicPlanImporterForTests.run(directory)
        let hall = try #require(rooms.firstIndex { $0.extracted.room.name == "Made-up Hall" })
        rooms[hall].adjoining[0].closet.openingIDs = ["door-99"]
        let inside = CaptureCommand.Magicplan.ClosetsInRooms(Self.bare(rooms))
        #expect(inside.parents.isEmpty && inside.rooms.isEmpty)
        #expect(inside.refusals == [hall: ["Closet was not attached: The room has no 'door-99'."]])
    }

    /// A closet lower than its door goes into no room, and the command says why (decision 1430).
    @Test func aClosetLowerThanItsDoorIsNotWrittenInsideItsRoom() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let points = [Vec2(x: 0, z: 0), Vec2(x: 3, z: 0), Vec2(x: 3, z: 3), Vec2(x: 0, z: 3)]
        try SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(
                        type: "Bedroom", label: "Made-up Bedroom", origin: Vec2(x: 0, z: 0), points: points,
                        ceilingHeight: 2.4,
                        items: [.init(element: .door, symbolID: "doorhinged", wallIndex: 1, u: 0.5, width: 0.8)]),
                    .init(
                        type: "Closet", label: "Made-up Closet", origin: Vec2(x: 3.12, z: 0), points: points,
                        ceilingHeight: 1.9, items: []),
                ])
        ]).write(to: directory)
        let files = try roomFiles(directory, into: directory.appending(path: "rooms"), ["--attach-closets"])
        // The closet, lower than its own side of the door, does not validate as a room either, so it has no file.
        #expect(Array(files.keys) == ["made-up-bedroom.room.json"] && files.values.allSatisfy { $0.closets == nil })
        #expect(
            try printed(directory).contains {
                $0.contains("its ceiling height is 1.90 m, below the top of opening 'door-1' (2.04 m)")
            })

        // A proposal that is low all the same is refused by the answer, in words.
        var rooms = try MagicPlanImporterForTests.run(directory)
        let closet = Closet(
            id: "closet", outline: points.map { $0 + Vec2(x: 3.12, z: 0) }, ceilingHeight: 1.9, openingIDs: ["door-1"])
        rooms[0].adjoining = [
            ClosetProposal(foundIndex: 1, closet: closet, recognized: true, ceilingUnconfirmed: false, gap: 0.12)
        ]
        let inside = CaptureCommand.Magicplan.ClosetsInRooms(Self.bare(rooms))
        #expect(inside.rooms.isEmpty)
        #expect(inside.refusals[0]?.first?.contains("is 1.90 m, below the top of opening 'door-1'") == true)
    }

    @Test func twoClosetsThatOpenIntoEachOtherDoNotBothVanish() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        // Two closets side by side, one door between them and no other room.
        let points = [Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), Vec2(x: 2, z: 2), Vec2(x: 0, z: 2)]
        func closet(_ label: String, x: Double, wall: Int) -> SyntheticMagicPlanExport.RoomSpec {
            .init(
                type: "Closet", label: label, origin: Vec2(x: x, z: 0), points: points, ceilingHeight: 2.4,
                items: [.init(element: .door, symbolID: "doorhinged", wallIndex: wall, u: 0.5, width: 0.8)])
        }
        try SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, rooms: [closet("Made-up East", x: 0, wall: 1), closet("Made-up West", x: 2.12, wall: 3)])
        ]).write(to: directory)
        let files = try roomFiles(directory, into: directory.appending(path: "rooms"), ["--attach-closets"])
        #expect(files.count == 1)
        #expect(files.values.first?.closets?.count == 1)
    }

    @Test func attachClosetsWithUpdateIsAUsageError() {
        #expect {
            _ = try AtelierCommand.parseAsRoot([
                "capture", "magicplan", "/nonexistent/plan", "--update", "--house", "/nonexistent/house",
                "--attach-closets",
            ])
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
                && AtelierCommand.message(for: error).contains("--attach-closets")
                && AtelierCommand.message(for: error).contains("--accept-closets")
        }
    }

    @Test func synthesizeClosetsWritesABedroomWithAReachIn() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let plan = directory.appending(path: "plan")
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "bedroom-rect", "--closets", "--output", plan.path,
            "--fixtures", fixtures.path,
        ])
        try command.run()
        let rooms = try MagicPlanImporterForTests.run(plan)
        #expect(rooms.map(\.extracted.room.name) == ["Bedroom", "Made-up Reach-in"])
        #expect(rooms[0].adjoining.map(\.closet.name) == ["Made-up Reach-in"])
        let files = try roomFiles(plan, into: directory.appending(path: "rooms"), ["--attach-closets"])
        #expect(Array(files.keys) == ["bedroom.room.json"])
        #expect(files["bedroom.room.json"]?.closets?.map(\.name) == ["Made-up Reach-in"])
    }

    /// The flag also adds a closet left out of an earlier update.
    @Test func acceptClosetsHelpNamesTheClosetsLeftOutBefore() {
        let help = AtelierCommand.helpMessage(for: CaptureCommand.Magicplan.self, columns: 1_000)
        #expect(help.contains("add the closets that are new in the plan, and those an earlier plan had that the room"))
    }

    @Test func acceptClosetsNeedsUpdate() {
        #expect {
            _ = try AtelierCommand.parseAsRoot([
                "capture", "magicplan", "/nonexistent/plan", "--output", "/nonexistent/rooms", "--accept-closets",
            ])
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
                && AtelierCommand.message(for: error).contains("--accept-closets needs --update.")
        }
    }

    @Test func closetsWithAfterWritesTheSuite() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (before, after) = (directory.appending(path: "before"), directory.appending(path: "after"))
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--closets", "--output", before.path, "--after", after.path,
        ])
        try command.run()
        let pair = SyntheticMagicPlanUpdate.closetPair()
        for (folder, export) in [(before, pair.before), (after, pair.after)] {
            #expect(
                try String(contentsOf: folder.appending(path: "plan.xml"), encoding: .utf8) == export.planXML())
        }
    }

    /// A floor of four rooms for a turn through a plan's updates (decision 2092).
    @Test func severalRoomsWritesFourRooms() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let (before, after) = (directory.appending(path: "before"), directory.appending(path: "after"))
        let arguments = [
            "capture", "synthesize-magicplan", "--room", "living-rect", "--several-rooms", "--output", before.path,
        ]
        var command = try AtelierCommand.parseAsRoot(
            arguments + ["--after", after.path, "--fixtures", fixtures.path])
        try command.run()
        for folder in [before, after] {
            let rooms = try MagicPlanImporter(capturedAt: Date()).importPlan(
                planXML: MagicPlanImporter.planData(at: folder)
            ).rooms
            #expect(rooms.map(\.sourceLabel) == SyntheticMagicPlanUpdate.severalNames)
            #expect(Set(rooms.compactMap(\.extracted.room.sourceUID)).count == 4)
        }
        #expect(throws: (any Error).self) { try AtelierCommand.parseAsRoot(arguments) }
    }

    /// Each found room's floor type is printed; a closet written inside another room's file has none there.
    @Test func theFloorTypesArePrinted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesize(into: directory, traps: true)
        let rooms = try MagicPlanImporter(capturedAt: Date()).importPlan(
            planXML: MagicPlanImporter.planData(at: directory)
        ).rooms
        let floors = rooms.map { found in
            CaptureCommand.Magicplan.lines(found, stem: "made-up").filter { $0.hasPrefix("  Floor: ") }
        }
        #expect(
            floors == [
                ["  Floor: wood, from MagicPlan's 'Hardwood'"], ["  Floor: carpet, from MagicPlan's 'Carpet'"],
                ["  Floor: tile, from MagicPlan's 'Tile'"], ["  Floor: concrete, from MagicPlan's 'Concrete'"],
                ["  Floor: other, from MagicPlan's 'Made-up Cork'"], [], ["  Floor: wood, from MagicPlan's 'Decking'"],
            ])
        let inside = CaptureCommand.Magicplan.lines(rooms[3], stem: "made-up", insideRooms: ["Made-up Hall"])
        #expect(!inside.contains { $0.hasPrefix("  Floor: ") })
    }

    /// The pair with closets is a made-up suite of its own, so it takes no fixture room and no traps.
    @Test(arguments: [["--room", "bedroom-rect"], ["--traps"]])
    func closetsWithAfterTakesNothingElse(other: [String]) throws {
        #expect {
            _ = try AtelierCommand.parseAsRoot(
                [
                    "capture", "synthesize-magicplan", "--closets", "--output", "/nonexistent/a", "--after",
                    "/nonexistent/b",
                ] + other)
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2 && AtelierCommand.message(for: error).contains("--closets")
        }
    }

    @Test(arguments: [["--traps"]])
    func closetsWithTrapsIsAUsageError(other: [String]) {
        #expect {
            _ = try AtelierCommand.parseAsRoot(
                [
                    "capture", "synthesize-magicplan", "--room", "bedroom-rect", "--output", "/nonexistent/a",
                    "--closets",
                ] + other)
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2 && AtelierCommand.message(for: error).contains("--closets")
        }
    }

    // MARK: --cabinets (decision 1373)

    private func synthesizeCabinets(_ room: String, into folder: URL) throws {
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", room, "--cabinets", "--output", folder.path, "--fixtures",
            fixtures.path,
        ])
        try command.run()
    }

    @Test func synthesizeCabinetsWritesThem() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try synthesizeCabinets("dining-rect", into: directory)
        let xml = try String(contentsOf: directory.appending(path: "plan.xml"), encoding: .utf8)
        for symbol in ["basecabinet15.us", "basecabinetfiller.us", "islandkitchen"] {
            #expect(xml.components(separatedBy: "symbol=\"\(symbol)\"").count == 2)
        }
        #expect(xml.components(separatedBy: "symbol=\"wallcabinet\"").count == 4)
        #expect(try MagicPlanImporterForTests.run(directory).allSatisfy { $0.issues.isEmpty })
    }

    @Test func cabinetsInARoomWithNoFreeWallIsAUsageError() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        #expect {
            try synthesizeCabinets("living-dining-open", into: directory)
        } throws: { error in
            AtelierCommand.exitStatus(for: error) == 2
                && AtelierCommand.message(for: error).contains("living-dining-open")
        }
        #expect(!FileManager.default.fileExists(atPath: directory.appending(path: "plan.xml").path))
    }

    /// With `--after`, a cabinet kept, one moved, one gone and one new (decision 1378).
    @Test func cabinetsWithAfterAreInBothPlans() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var command = try AtelierCommand.parseAsRoot([
            "capture", "synthesize-magicplan", "--room", "living-rect", "--cabinets", "--output",
            directory.appending(path: "before").path, "--after", directory.appending(path: "after").path,
            "--fixtures", fixtures.path,
        ])
        try command.run()
        typealias UID = SyntheticMagicPlanUpdate.CabinetUID
        for (folder, uids, missing) in [
            ("before", [UID.kept, UID.moved, UID.gone], UID.added),
            ("after", [UID.kept, UID.moved, UID.added], UID.gone),
        ] {
            let xml = try String(contentsOf: directory.appending(path: "\(folder)/plan.xml"), encoding: .utf8)
            #expect(uids.allSatisfy(xml.contains) && !xml.contains(missing))
        }
    }
}

/// The importer's result for a folder, for the printing tests.
private enum MagicPlanImporterForTests {
    static func run(_ folder: URL) throws -> [AtelierStudio.MagicPlanImport.Found] {
        try AtelierStudio.MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
            .importPlan(at: folder).rooms
    }
}
