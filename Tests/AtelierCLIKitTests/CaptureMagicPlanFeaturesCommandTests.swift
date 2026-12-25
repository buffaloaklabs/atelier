import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

/// The fixed objects `atelier capture magicplan` lists, and brings in with `--accept-features` (decision 1374), on
/// made-up plans only.
@Suite(.serialized)
struct CaptureMagicPlanFeaturesCommandTests {
    private typealias Magicplan = CaptureCommand.Magicplan

    private let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures")

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    /// `dining-rect` with the made-up cabinets, written to `folder`.
    private func writeCabinets(to folder: URL) throws {
        var export = SyntheticMagicPlanExport.row(of: [
            try FixtureCatalog(root: fixtures).room("dining-rect").validated()
        ])
        try export.addCabinets()
        try export.write(to: folder)
    }

    /// A bedroom with an island and a reach-in closet with a cabinet of its own, written to `folder`.
    private func writeClosets(to folder: URL) throws {
        var export = SyntheticMagicPlanExport.withClosets([
            try FixtureCatalog(root: fixtures).room("bedroom-rect").validated()
        ])
        export.floors[0].rooms[0].furniture.append(
            .plain("islandkitchen", width: 1, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 2), uid: "mu-island"))
        export.floors[0].rooms[1].furniture.append(
            .plain("islandkitchen", width: 0.3, depth: 0.3, height: 0.9, at: Vec2(x: 0.4, z: 0.3), uid: "mu-inside"))
        try export.write(to: folder)
    }

    private func rooms(_ plan: URL, into output: URL, _ extra: [String] = []) throws -> [String: Room] {
        var command = try AtelierCommand.parseAsRoot(
            ["capture", "magicplan", plan.path, "--output", output.path] + extra)
        try command.run()
        let names = try FileManager.default.contentsOfDirectory(atPath: output.path)
        return try Dictionary(
            uniqueKeysWithValues: names.map {
                let data = try Data(contentsOf: output.appending(path: $0))
                return ($0, try ContractCoding.decoder.decode(Room.self, from: data))
            })
    }

    private func features(_ plan: URL, accepting: Bool) throws -> Magicplan.FeaturesInRooms {
        let data = try Data(contentsOf: plan.appending(path: "plan.xml"))
        let found = try MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
            .importPlan(planXML: data).rooms
        return Magicplan.FeaturesInRooms(
            found, readings: FeatureReading.read(planXML: data, rooms: found), accepting: accepting)
    }

    @Test func theProposalsPrintByRunAndNoneAreWritten() throws {
        try withDirectory { directory in
            let plan = directory.appending(path: "plan")
            try writeCabinets(to: plan)
            let written = try rooms(plan, into: directory.appending(path: "rooms"))
            #expect(written.count == 1 && written.values.allSatisfy { $0.fixedFeatures.isEmpty })
            #expect(written.values.allSatisfy { $0.schemaVersion < Room.cabinetrySchemaVersion })

            let features = try features(plan, accepting: false)
            let lines = features.lines(for: 0)
            #expect(lines[0] == "  Fixed objects:")
            #expect(lines[1].hasPrefix("    Base cabinets along wall-") && lines[1].hasSuffix("with 3 wall cabinets"))
            #expect(lines[2...9].allSatisfy { $0.hasPrefix("      ") && $0.contains(" against wall-") })
            #expect(lines[10].hasPrefix("    ") && lines[10].contains("sland near wall-"))
            #expect(lines[11] == "    1 other object not brought over" && lines.count == 12)
            #expect(!lines.contains { $0.contains("not brought in") })
            #expect(
                features.hint(for: [0]) == "Run again with --accept-features to bring in 9 fixed objects.")
            #expect(features.hint(for: []) == nil)
        }
    }

    @Test func acceptFeaturesWritesTheRecommendedOnes() throws {
        try withDirectory { directory in
            let plan = directory.appending(path: "plan")
            try writeCabinets(to: plan)
            let written = try rooms(plan, into: directory.appending(path: "rooms"), ["--accept-features"])
            let room = try #require(written.values.first)
            #expect(
                room.fixedFeatures.map(\.id) == (1...5).map { "baseCabinet-\($0)" }
                    + (1...3).map { "wallCabinet-\($0)" } + ["island-1"])
            #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
            #expect(try room.validated() == room)
            let features = try features(plan, accepting: true)
            #expect(features.lines(for: 0)[0] == "  Fixed objects, 9 of 9 brought in:")
            #expect(features.hint(for: [0]) == nil)
        }
    }

    @Test func whatIsNotRecommendedIsLeftOutAndSaidSo() throws {
        try withDirectory { directory in
            let plan = directory.appending(path: "plan")
            var export = SyntheticMagicPlanExport.row(of: [
                try FixtureCatalog(root: fixtures).room("dining-rect").validated()
            ])
            export.floors[0].rooms[0].furniture = [
                .plain("radiator2", width: 0.4, depth: 0.2, height: 0.6, at: Vec2(x: 1.5, z: 1.5), uid: "mu-radiator")
            ]
            try export.write(to: plan)
            let written = try rooms(plan, into: directory.appending(path: "rooms"), ["--accept-features"])
            #expect(written.values.allSatisfy { $0.fixedFeatures.isEmpty })
            let lines = try features(plan, accepting: true).lines(for: 0)
            #expect(lines[0] == "  Fixed objects, 0 of 1 brought in:")
            #expect(lines[1].contains("matched by name") && lines[1].hasSuffix(": not brought in"))
            #expect(try features(plan, accepting: false).hint(for: [0]) == nil)
        }
    }

    @Test func acceptFeaturesCombinesWithAttachClosets() throws {
        try withDirectory { directory in
            let plan = directory.appending(path: "plan")
            try writeClosets(to: plan)
            let written = try rooms(
                plan, into: directory.appending(path: "rooms"), ["--accept-features", "--attach-closets"])
            #expect(Array(written.keys) == ["bedroom.room.json"])
            let room = try #require(written["bedroom.room.json"])
            #expect(room.fixedFeatures.map(\.sourceUID) == ["mu-island"])
            #expect(room.closets?.map(\.name) == ["Made-up Reach-in"])
            // The closet's own goes into the closet (decision 1819), numbered after the room's.
            let held = try #require(room.closets?.first?.fixedFeatures)
            #expect(held.map(\.id) == ["island-2"] && held.map(\.sourceUID) == ["mu-inside"])
            #expect(room.schemaVersion == 12)
            let closets = Magicplan.ClosetsInRooms(try features(plan, accepting: true))
            #expect(closets.builtIns[1]?.brought == ["1/mu-inside"] && closets.refusals.isEmpty)
            // Without the flag the file holds none, at the version it had.
            let bare = try rooms(plan, into: directory.appending(path: "bare"), ["--attach-closets"])
            #expect(bare["bedroom.room.json"]?.allFixedFeatures.isEmpty == true)
            #expect(bare["bedroom.room.json"]?.schemaVersion == 10)
        }
    }

    /// What the closet has in its plan is listed under it (decision 1819), and what is still to supply only of a room with a
    /// file to supply it in.
    @Test func theCommandNamesTheClosetsCabinets() throws {
        try withDirectory { directory in
            var export = SyntheticMagicPlanExport.withClosets([
                try FixtureCatalog(root: fixtures).room("bedroom-rect").validated()
            ])
            // No height, so it is assumed and asked for.
            export.floors[0].rooms[1].furniture = [
                .plain("islandkitchen", width: 0.3, depth: 0.3, at: Vec2(x: 0.4, z: 0.3), uid: "mu-inside")
            ]
            try export.write(to: directory)
            let features = try features(directory, accepting: true)
            let inCloset = try #require(Magicplan.ClosetsInRooms(features).builtIns[1])
            let listed = Magicplan.FeaturesInRooms.lines(inCloset.features, brought: inCloset.brought)
            #expect(listed.first == "  Fixed objects, 1 of 1 brought in:" && listed.count == 2, "\(listed)")
            #expect(listed.last?.contains("the closet's wall ") == true, "\(listed)")
            let closet = features.rooms[1]
            #expect(Magicplan.lines(closet, stem: "closet").contains { $0.contains("island-1") })
            let inside = Magicplan.lines(closet, stem: "closet", insideRooms: ["Bedroom"])
            #expect(!inside.contains { $0.contains("island-1") })
        }
    }

    /// What `run()` prints under a closet written inside its room, and nowhere else.
    @Test func attachClosetsPrintsWhatTheClosetHas() throws {
        try withDirectory { directory in
            let plan = directory.appending(path: "plan")
            try writeClosets(to: plan)
            func printed(_ extra: [String]) throws -> [String] {
                let lines = PrintedLines()
                try Magicplan.$output.withValue({ lines.add($0) }) {
                    _ = try rooms(plan, into: directory.appending(path: "rooms-\(extra.count)"), extra)
                }
                return lines.all
            }
            let attached = try printed(["--attach-closets"])
            #expect(attached.filter { $0.contains("the closet's wall ") }.count == 1, "\(attached)")
            #expect(attached.contains("Plan:"))
            #expect(attached.last == "Run again with --accept-features to bring in 2 fixed objects.")
            #expect(try !printed([]).contains { $0.contains("the closet's wall ") })
        }
    }

    @Test func aRoomThatWouldNotValidateWithThemIsWrittenWithout() throws {
        try withDirectory { directory in
            try writeCabinets(to: directory)
            let data = try Data(contentsOf: directory.appending(path: "plan.xml"))
            let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms
            var reading = FeatureReading.read(planXML: data, rooms: found)[0]
            reading.proposals[0].feature.height = -1
            let features = Magicplan.FeaturesInRooms(found, readings: [reading], accepting: true)
            #expect(features.rooms[0].extracted.room == found[0].extracted.room)
            #expect(features.lines(for: 0)[0] == "  Fixed objects, 0 of 9 brought in:")
            #expect(features.lines(for: 0).last?.hasPrefix("    Not brought in: ") == true)
        }
    }

    @Test func aRoomWithoutFixedObjectsPrintsNothingMore() throws {
        try withDirectory { directory in
            try SyntheticMagicPlanExport.row(of: [
                try FixtureCatalog(root: fixtures).room("dining-rect").validated()
            ]).write(to: directory)
            #expect(try features(directory, accepting: false).lines(for: 0).isEmpty)
            #expect(try features(directory, accepting: true).lines(for: 0).isEmpty)
        }
    }

    @Test func acceptFeaturesNoLongerNeedsUpdate() throws {
        _ = try AtelierCommand.parseAsRoot([
            "capture", "magicplan", "/nonexistent/plan", "--output", "/nonexistent/rooms", "--accept-features",
        ])
    }
}

/// The lines a command prints, in order.
private final class PrintedLines: Sendable {
    private let lines = Mutex<[String]>([])
    var all: [String] { lines.withLock { $0 } }
    func add(_ line: String) { lines.withLock { $0.append(line) } }
}
