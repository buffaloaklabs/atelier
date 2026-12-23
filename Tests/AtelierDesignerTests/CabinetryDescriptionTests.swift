import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// How the room's text describes cabinetry: runs of like cabinets on one line, and how high a cabinet hangs (decision
/// 1368). Every room is made up.
struct CabinetryDescriptionTests {
    private static let fixtures = FixtureCatalog(root: fixturesRoot)
    private static let navy = SurfaceFinish(
        kind: .paint, color: LabColor(l: 24, a: 1, b: -18), name: "Made-up Navy", source: .lab)

    /// The lines under "Fixed features".
    private static func featureLines(_ room: Room) throws -> [String] {
        let lines = RoomDescriber.describe(try room.validated()).components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.hasPrefix("Fixed features") }) + 1
        return Array(lines[start...].prefix { !$0.isEmpty })
    }

    /// `dining-cabinets` with `features` in place of its own.
    private static func room(_ features: [FixedFeature]) throws -> Room {
        var room = try Self.fixtures.room("dining-cabinets")
        room.fixedFeatures = features
        return room
    }

    /// A cabinet 0.6 m wide with its back on `wall-1` (x = 0), its middle at `z`.
    private static func cabinet(
        _ id: String, _ kind: FixedFeature.Kind = .baseCabinet, z: Double, depth: Double = 0.61,
        height: Double = 0.914, elevation: Double? = nil
    ) -> FixedFeature {
        FixedFeature(
            id: id, kind: kind,
            footprint: OrientedBox(center: Vec2(x: depth / 2, z: z), width: 0.6, depth: depth, yawDegrees: 90),
            height: height, blocksFloor: kind.defaultBlocksFloor, elevation: elevation)
    }

    @Test func aWallCabinetSaysHowHighItHangs() throws {
        let lines = try Self.featureLines(
            Self.room([
                Self.cabinet("wallCabinet-2", .wallCabinet, z: 0.9, depth: 0.33, height: 0.762, elevation: 1.372)
            ]))
        #expect(
            lines == [
                "- wallCabinet-2, a wall cabinet hung 1.37 m above the floor, 0.76 m tall, that does not block the "
                    + "floor: corners (0.33, 1.20), (0.33, 0.60), (0.00, 0.60), (0.00, 1.20); its front runs from "
                    + "(0.33, 1.20) to (0.33, 0.60) and faces yaw 90°."
            ])
    }

    @Test func aRunOfLikeCabinetsIsOneLine() throws {
        let lines = try Self.featureLines(try Self.fixtures.room("dining-cabinets"))
        #expect(lines.count == 4)
        #expect(
            lines[0] == "- baseCabinet-1 to baseCabinet-4, 4 base cabinets in a run along wall-1 that block the floor, "
                + "0.91 m tall: corners (0.61, 2.40), (0.61, 0.00), (0.00, 0.00), (0.00, 2.40); their front runs from "
                + "(0.61, 2.40) to (0.61, 0.00) and faces yaw 90°.")
        #expect(
            lines[1] == "- wallCabinet-1 to wallCabinet-3, 3 wall cabinets in a run along wall-1 hung 1.37 m above the "
                + "floor, 0.76 m tall, that do not block the floor: corners (0.33, 1.80), (0.33, 0.00), (0.00, 0.00), "
                + "(0.00, 1.80); their front runs from (0.33, 1.80) to (0.33, 0.00) and faces yaw 90°.")
    }

    @Test func aRunsOddMemberKeepsItsOwnLine() throws {
        let lines = try Self.featureLines(try Self.fixtures.room("dining-cabinets"))
        #expect(lines[2].hasPrefix("- tallCabinet-1, a tall cabinet that blocks the floor, 2.13 m tall: corners "))
        #expect(lines[3].hasPrefix("- island-1, an island that blocks the floor, 0.91 m tall: corners "))
        // One of another height, at the run's end.
        let odd = try Self.featureLines(
            Self.room([
                Self.cabinet("baseCabinet-1", z: 0.3), Self.cabinet("baseCabinet-2", z: 0.9),
                Self.cabinet("baseCabinet-3", z: 1.5, height: 0.76),
            ]))
        #expect(odd.count == 2)
        #expect(odd[0].hasPrefix("- baseCabinet-1 and baseCabinet-2, 2 base cabinets in a run along wall-1 "))
        #expect(odd[1].hasPrefix("- baseCabinet-3, a base cabinet that blocks the floor, 0.76 m tall: "))
    }

    /// IDs with a gap between them are each named.
    @Test func idsThatAreNotConsecutiveAreAllNamed() throws {
        let lines = try Self.featureLines(
            Self.room([
                Self.cabinet("baseCabinet-1", z: 0.3), Self.cabinet("baseCabinet-2", z: 0.9),
                Self.cabinet("baseCabinet-5", z: 1.5),
            ]))
        #expect(lines.count == 1)
        #expect(lines[0].hasPrefix("- baseCabinet-1, baseCabinet-2 and baseCabinet-5, 3 base cabinets in a run "))
        // Numbered against the wall's direction, they are still consecutive.
        let reversed = try Self.featureLines(
            Self.room([
                Self.cabinet("baseCabinet-3", z: 0.3), Self.cabinet("baseCabinet-2", z: 0.9),
                Self.cabinet("baseCabinet-1", z: 1.5),
            ]))
        #expect(reversed.count == 1)
        #expect(reversed[0].hasPrefix("- baseCabinet-1 to baseCabinet-3, 3 base cabinets "))
    }

    /// The box printed holds nothing but the cabinets named: a tall cabinet between them, a shallower one beside them
    /// or a corner parts them.
    @Test func aLinesBoxHoldsOnlyItsCabinets() throws {
        let parted = try Self.featureLines(
            Self.room([
                Self.cabinet("baseCabinet-1", z: 0.3), Self.cabinet("baseCabinet-2", z: 0.9),
                Self.cabinet("tallCabinet-1", .tallCabinet, z: 1.5, height: 2.134),
                Self.cabinet("baseCabinet-3", z: 2.1), Self.cabinet("baseCabinet-4", z: 2.7),
                Self.cabinet("baseCabinet-5", z: 3.3, depth: 0.33),
            ]))
        #expect(
            parted.map { String($0.prefix { $0 != "," }) } == [
                "- baseCabinet-1 and baseCabinet-2", "- tallCabinet-1", "- baseCabinet-3 and baseCabinet-4",
                "- baseCabinet-5",
            ])
        // `wall-4` is z = 0, from (5.2, 0) to (0, 0): two cabinets on it reach the corner cabinet of `wall-1`.
        let onWall4 = [1.0, 1.6].enumerated().map { index, x in
            FixedFeature(
                id: "baseCabinet-\(index + 3)", kind: .baseCabinet,
                footprint: OrientedBox(center: Vec2(x: x - 0.08, z: 0.305), width: 0.6, depth: 0.61, yawDegrees: 0),
                height: 0.914, blocksFloor: true)
        }
        let corner = try Self.room(
            [Self.cabinet("baseCabinet-1", z: 0.3), Self.cabinet("baseCabinet-2", z: 0.9)] + onWall4)
        #expect(CabinetRuns.find(in: try corner.validated()).count == 1)
        let lines = try Self.featureLines(corner)
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("- baseCabinet-1 and baseCabinet-2, 2 base cabinets in a run along wall-1 "))
        #expect(lines[1].hasPrefix("- baseCabinet-3 and baseCabinet-4, 2 base cabinets in a run along wall-4 "))
    }

    /// Each is within the tolerance of the one beside it, but not of the first: what a stretch's box takes in beyond its
    /// first cabinet does not add up.
    @Test func depthsThatCreepPartTheLine() throws {
        let cabinets = [0.60, 0.615, 0.63, 0.645].enumerated().map { index, depth in
            Self.cabinet("baseCabinet-\(index + 1)", z: 0.3 + 0.6 * Double(index), depth: depth)
        }
        #expect(CabinetRuns.find(in: try Self.room(cabinets).validated()).count == 1)
        let lines = try Self.featureLines(Self.room(cabinets))
        try #require(lines.count == 2)
        #expect(lines[0].hasPrefix("- baseCabinet-1 and baseCabinet-2, 2 base cabinets in a run along wall-1 "))
        #expect(lines[1].hasPrefix("- baseCabinet-3 and baseCabinet-4, 2 base cabinets in a run along wall-1 "))
    }

    /// Cabinets on no wall name none.
    @Test func aFreeStandingRunNamesNoWall() throws {
        let free = [2.0, 2.6].enumerated().map { index, x in
            FixedFeature(
                id: "shelving-\(index + 1)", kind: .shelving,
                footprint: OrientedBox(center: Vec2(x: x, z: 2), width: 0.6, depth: 0.3, yawDegrees: 0), height: 1.2,
                blocksFloor: true)
        }
        #expect(
            try Self.featureLines(Self.room(free)) == [
                "- shelving-1 and shelving-2, 2 units of built-in shelving in a run that block the floor, 1.20 m tall: "
                    + "corners (1.70, 2.15), (2.90, 2.15), (2.90, 1.85), (1.70, 1.85); their front runs from "
                    + "(1.70, 2.15) to (2.90, 2.15) and faces yaw 0°."
            ])
        #expect(
            try Self.featureLines(Self.room([free[0]]))[0]
                .hasPrefix("- shelving-1, built-in shelving that blocks the floor, 1.20 m tall: "))
    }

    @Test func noLineNamesAFinish() throws {
        var room = try Self.fixtures.room("dining-cabinets")
        for index in room.fixedFeatures.indices {
            room.fixedFeatures[index].bodyFinish = Self.navy
            if room.fixedFeatures[index].kind.takesCounter { room.fixedFeatures[index].counterFinish = Self.navy }
        }
        let text = RoomDescriber.describe(try room.validated())
        #expect(!text.localizedCaseInsensitiveContains("navy"))
        #expect(!text.localizedCaseInsensitiveContains("paint"))
        var bare = room
        for index in bare.fixedFeatures.indices {
            bare.fixedFeatures[index].bodyFinish = nil
            bare.fixedFeatures[index].counterFinish = nil
        }
        #expect(text == RoomDescriber.describe(try bare.validated()))
    }

    /// The kinds from before cabinetry read as they did, side by side or not.
    @Test func aRoomWithoutCabinetryDescribesAsBefore() throws {
        let features = [0.3, 0.9].enumerated().map { index, z in
            Self.cabinet("builtIn-\(index + 1)", .builtIn, z: z)
        }
        #expect(
            try Self.featureLines(Self.room(features + [Self.cabinet("outlet-1", .outlet, z: 3, depth: 0.1)])) == [
                "- builtIn-1, a built-in that blocks the floor, 0.91 m tall: corners (0.61, 0.60), (0.61, 0.00), "
                    + "(0.00, 0.00), (0.00, 0.60); its front runs from (0.61, 0.60) to (0.61, 0.00) and faces yaw 90°.",
                "- builtIn-2, a built-in that blocks the floor, 0.91 m tall: corners (0.61, 1.20), (0.61, 0.60), "
                    + "(0.00, 0.60), (0.00, 1.20); its front runs from (0.61, 1.20) to (0.61, 0.60) and faces yaw 90°.",
                "- outlet-1, a outlet that blocks the floor, 0.91 m tall: corners (0.10, 3.30), (0.10, 2.70), "
                    + "(0.00, 2.70), (0.00, 3.30); its front runs from (0.10, 3.30) to (0.10, 2.70) and faces yaw 90°.",
            ])
    }
}
