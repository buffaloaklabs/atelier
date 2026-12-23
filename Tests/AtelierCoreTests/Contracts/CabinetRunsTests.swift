import Foundation
import Testing

@testable import AtelierCore

/// A room's cabinet runs found from its features (decision 1363).
struct CabinetRunsTests {
    /// A made-up room 5 m by 4 m, counterclockwise from above: `left` runs down the page from the origin, `bottom` to
    /// the right, `right` up and `top` back to the left.
    private static let walls = [
        Wall(id: "left", start: Vec2(x: 0, z: 0), end: Vec2(x: 0, z: 4), height: 2.5),
        Wall(id: "bottom", start: Vec2(x: 0, z: 4), end: Vec2(x: 5, z: 4), height: 2.5),
        Wall(id: "right", start: Vec2(x: 5, z: 4), end: Vec2(x: 5, z: 0), height: 2.5),
        Wall(id: "top", start: Vec2(x: 5, z: 0), end: Vec2(x: 0, z: 0), height: 2.5),
    ]

    private static func feature(
        _ id: String, _ kind: FixedFeature.Kind = .baseCabinet, x: Double, z: Double, width: Double = 0.6,
        depth: Double = 0.6, yaw: Double = 0
    ) -> FixedFeature {
        FixedFeature(
            id: id, kind: kind,
            footprint: OrientedBox(center: Vec2(x: x, z: z), width: width, depth: depth, yawDegrees: yaw),
            height: 0.75, blocksFloor: kind.defaultBlocksFloor, elevation: kind == .wallCabinet ? 1.37 : nil)
    }

    /// A wall cabinet 0.3 m deep on the bottom wall.
    private static func hung(_ id: String, x: Double, width: Double = 0.6) -> FixedFeature {
        feature(id, .wallCabinet, x: x, z: 3.85, width: width, depth: 0.3, yaw: 180)
    }

    /// Base cabinets 0.6 m wide side by side on the bottom wall, the first centered at `x`.
    private static func bases(_ ids: [String], from x: Double) -> [FixedFeature] {
        ids.enumerated().map { feature($1, x: x + 0.6 * Double($0), z: 3.7, yaw: 180) }
    }

    private func find(_ features: [FixedFeature]) -> [CabinetRun] {
        CabinetRuns.find(among: features, walls: Self.walls)
    }

    private func members(_ features: [FixedFeature]) -> [[String]] {
        find(features).map(\.memberIDs)
    }

    private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

    @Test func aStraightRunIsOneRun() throws {
        let runs = find(Self.bases(["d", "b", "a", "c"], from: 1))
        let run = try #require(runs.first)
        #expect(runs.count == 1)
        #expect(run.id == "run:d")
        #expect(run.memberIDs == ["d", "b", "a", "c"])
        #expect(run.wallIDs == ["bottom"])
        #expect(close(run.length, 2.4))
    }

    @Test func anLShapedRunTurnsTheCorner() throws {
        // Two on the left wall, the second in the corner, then two along the bottom wall.
        let features = [
            Self.feature("left-1", x: 0.3, z: 3.1, yaw: 90), Self.feature("left-2", x: 0.3, z: 3.7, yaw: 90),
            Self.feature("bottom-1", x: 0.9, z: 3.7, yaw: 180), Self.feature("bottom-2", x: 1.5, z: 3.7, yaw: 180),
        ]
        let runs = find(features)
        let run = try #require(runs.first)
        #expect(runs.count == 1)
        #expect(run.memberIDs == ["left-1", "left-2", "bottom-1", "bottom-2"])
        #expect(run.wallIDs == ["left", "bottom"])
        #expect(close(run.length, 2.4))
    }

    /// Every reader of "hangs" asks the feature (decision 1363); a wall cabinet that blocks the floor stands.
    @Test func aFeatureSaysWhetherItHangs() {
        func hangs(_ kind: FixedFeature.Kind, blocksFloor: Bool, elevation: Double?) -> Bool {
            var feature = Self.feature("a", kind, x: 1, z: 1)
            feature.blocksFloor = blocksFloor
            feature.elevation = elevation
            return feature.hangs
        }
        #expect(hangs(.wallCabinet, blocksFloor: false, elevation: 1.37))
        #expect(hangs(.wallCabinet, blocksFloor: false, elevation: nil))
        #expect(!hangs(.wallCabinet, blocksFloor: true, elevation: 1.37))
        #expect(hangs(.shelving, blocksFloor: false, elevation: 1.5))
        #expect(!hangs(.shelving, blocksFloor: false, elevation: nil))
        #expect(!hangs(.baseCabinet, blocksFloor: true, elevation: nil))
    }

    /// An L-shaped outline 5 m by 4 m whose corner at (2, 2) points into the room. Its two short walls are "ledge", z = 2
    /// from there to the right, and "drop", x = 2 from there down the page; a cabinet each side of the corner touches
    /// the other only there, and each measures along its own wall.
    @Test func aRunGoesAroundACornerThatPointsIntoTheRoom() throws {
        let corners = [(0.0, 0.0), (0, 4), (2, 4), (2, 2), (5, 2), (5, 0)].map { Vec2(x: $0.0, z: $0.1) }
        let names = ["left", "bottom", "drop", "ledge", "right", "top"]
        let walls = names.indices.map { index in
            Wall(id: names[index], start: corners[index], end: corners[(index + 1) % corners.count], height: 2.5)
        }
        let onDrop = Self.feature("drop-1", x: 1.7, z: 2.3, yaw: 270)
        let onLedge = [
            Self.feature("ledge-1", x: 2.3, z: 1.7, yaw: 180), Self.feature("ledge-2", x: 2.9, z: 1.7, yaw: 180),
        ]
        let around = CabinetRuns.find(among: onLedge + [onDrop], walls: walls)
        #expect(around.map(\.memberIDs) == [["drop-1", "ledge-1", "ledge-2"]])
        #expect(around.first?.wallIDs == ["drop", "ledge"])
        #expect(try close(#require(around.first).length, 1.8))
        // Along the bottom wall and up the drop: the corner cabinet backs on one of them alone.
        let inside = [
            Self.feature("bottom-1", x: 0.9, z: 3.7, yaw: 180), Self.feature("bottom-2", x: 1.7, z: 3.7, yaw: 180),
        ].map { feature in
            var feature = feature
            feature.footprint.width = feature.id == "bottom-1" ? 1 : 0.6
            return feature
        }
        let both = CabinetRuns.find(among: [onDrop] + inside, walls: walls)
        #expect(both.map(\.memberIDs) == [["bottom-1", "bottom-2"], ["drop-1"]])
        #expect(both.map(\.wallIDs) == [["bottom"], ["drop"]])
    }

    @Test func wallCabinetsOverPartOfARunJoinIt() throws {
        let features = Self.bases(["base-1", "base-2", "base-3"], from: 1) + [Self.hung("hung-1", x: 1.6)]
        let runs = find(features)
        let run = try #require(runs.first)
        #expect(runs.count == 1)
        // Level with `base-2`, which stands on the floor and so comes first.
        #expect(run.memberIDs == ["base-1", "base-2", "hung-1", "base-3"])
        // Counted once where the two overlap along the wall.
        #expect(close(run.length, 1.8))
    }

    @Test func wallCabinetsOverNothingChainTogether() {
        #expect(
            members([Self.hung("hung-1", x: 1), Self.hung("hung-2", x: 1.6), Self.hung("hung-3", x: 3)])
                == [["hung-1", "hung-2"], ["hung-3"]])
    }

    @Test func aWallCabinetOverTwoRunsJoinsOneAndBridgesNeither() {
        let first = Self.bases(["a"], from: 1)
        let second = Self.bases(["b"], from: 2)
        // The gap between the two is x 1.3 to 1.7.
        #expect(members(first + second + [Self.hung("hung", x: 1.6, width: 0.8)]) == [["a"], ["hung", "b"]])
        #expect(members(first + second + [Self.hung("hung", x: 1.5, width: 0.8)]) == [["a", "hung"], ["b"]])
    }

    @Test func aWallCabinetBesideOneThatJoinedARunDoesNotFollowIt() {
        let features = Self.bases(["base"], from: 1) + [Self.hung("over", x: 1), Self.hung("beside", x: 1.6)]
        #expect(members(features) == [["base", "over"], ["beside"]])
    }

    @Test func aWallCabinetWithNoHeightYetIsStillHung() {
        var unplaced = Self.hung("hung", x: 1.6)
        unplaced.elevation = nil
        #expect(!unplaced.isOverhead)
        #expect(
            members(Self.bases(["a"], from: 1) + Self.bases(["b"], from: 2.2) + [unplaced]) == [["a"], ["b"], ["hung"]])
    }

    @Test func shelvingChainsOnTheFloorAndJoinsWhenItHangs() {
        var shelves = Self.feature("shelves", .shelving, x: 1.6, z: 3.7, yaw: 180)
        let ends = Self.bases(["a"], from: 1) + Self.bases(["b"], from: 2.2)
        #expect(members(ends + [shelves]) == [["a", "shelves", "b"]])
        shelves.blocksFloor = false
        shelves.elevation = 1.4
        #expect(members(ends + [shelves]) == [["a"], ["b"], ["shelves"]])
    }

    @Test func anIslandIsItsOwnRun() throws {
        let island = Self.feature("island", .island, x: 1.3, z: 3.0, width: 1.5, depth: 0.8)
        let runs = find(Self.bases(["a", "b"], from: 1) + [island, Self.hung("hung", x: 1)])
        #expect(runs.map(\.memberIDs) == [["a", "hung", "b"], ["island"]])
        let run = try #require(runs.last)
        #expect(run.id == "run:island")
        #expect(run.wallIDs.isEmpty)
        #expect(close(run.length, 1.5))
    }

    @Test func boxesThreeCentimetersApartAreTwoRuns() {
        func pair(gap: Double) -> [FixedFeature] {
            Self.bases(["a"], from: 1) + Self.bases(["b"], from: 1.6 + gap)
        }
        #expect(members(pair(gap: 0.03)) == [["a"], ["b"]])
        #expect(members(pair(gap: CabinetRuns.joinTolerance)) == [["a", "b"]])
    }

    @Test func overlappingBoxesAreOneRun() throws {
        let runs = find(Self.bases(["a"], from: 1) + Self.bases(["b"], from: 1.4))
        #expect(runs.map(\.memberIDs) == [["a", "b"]])
        #expect(close(try #require(runs.first).length, 1.0))
    }

    /// Named so that their order by ID is not their order along the run.
    @Test func aRunOnNoWallIsAsLongAsItsCabinetsReach() throws {
        let features = ["c", "a", "e", "b", "d"].enumerated().map {
            Self.feature($1, x: 1 + 0.6 * Double($0), z: 2)
        }
        let run = try #require(find(features).first)
        #expect(run.memberIDs == ["c", "a", "e", "b", "d"])
        #expect(run.wallIDs.isEmpty)
        #expect(close(run.length, 3))
        // Turned as one, it is as long.
        let turned = (0..<5).map { index in
            let center = Vec2(x: 1.2, z: 2) + Vec2(x: 1, z: 0).rotated(byDegrees: 30) * (0.6 * Double(index))
            return Self.feature("t\(index)", x: center.x, z: center.z, yaw: 30)
        }
        let turnedRun = try #require(find(turned).first)
        #expect(turnedRun.memberIDs == ["t0", "t1", "t2", "t3", "t4"])
        #expect(close(turnedRun.length, 3))
    }

    /// Two on the bottom wall, then a peninsula of two into the room.
    @Test func aRunPartlyOnAWallAddsWhatStandsOffIt() throws {
        let features =
            Self.bases(["a", "b"], from: 1)
            + [Self.feature("p2", x: 1.6, z: 3.1, yaw: 90), Self.feature("p1", x: 1.6, z: 2.5, yaw: 90)]
        let run = try #require(find(features).first)
        #expect(run.memberIDs == ["a", "b", "p2", "p1"])
        #expect(run.wallIDs == ["bottom"])
        #expect(close(run.length, 1.2 + 1.2))
    }

    /// The label gives the length beside a count of the cabinets on the floor.
    @Test func aHungCabinetPastTheEndOfTheRunAddsNoLength() throws {
        let run = try #require(find(Self.bases(["a", "b"], from: 1) + [Self.hung("hung", x: 1.9, width: 0.9)]).first)
        #expect(run.memberIDs == ["a", "b", "hung"])
        #expect(close(run.length, 1.2))
        #expect(close(try #require(find([Self.hung("hung", x: 1.9, width: 0.9)]).first).length, 0.9))
    }

    /// The boxes around the footprints overlap; the footprints do not.
    @Test func turnedBoxesOverlapOnlyWhereTheirFootprintsDo() {
        let a = Self.feature("a", x: 2, z: 1.5, yaw: 45)
        let apart = Self.feature("b", x: 2.5, z: 2, yaw: 45)
        #expect(a.footprint.shape.boundingBox.max.x > apart.footprint.shape.boundingBox.min.x)
        #expect(a.footprint.shape.boundingBox.max.z > apart.footprint.shape.boundingBox.min.z)
        #expect(members([a, apart]) == [["a"], ["b"]])
        #expect(members([a, Self.feature("b", x: 2.4, z: 1.9, yaw: 45)]).count == 1)
        // A wall cabinet joins the run it is over, by the same footprints.
        var hung = Self.feature("hung", .wallCabinet, x: 2.5, z: 2, yaw: 45)
        #expect(members([a, hung]) == [["a"], ["hung"]])
        hung.footprint.center = Vec2(x: 2.4, z: 1.9)
        #expect(members([a, hung]).count == 1)
    }

    /// As an import turns them: one square to the wall and two a few degrees off it, either way.
    @Test func cabinetsAFewDegreesApartAreOneRun() throws {
        let features = [(1.0, 180.0), (1.6, 183), (2.2, 177)].enumerated().map {
            Self.feature("c\($0)", x: $1.0, z: 3.7, yaw: $1.1)
        }
        let run = try #require(find(features).first)
        #expect(run.memberIDs == ["c0", "c1", "c2"])
        #expect(run.wallIDs == ["bottom"])
        #expect(abs(run.length - 1.8) < 0.03)
    }

    @Test func aFireplaceIsInNoRun() {
        let fireplace = Self.feature("fireplace", .fireplace, x: 1.6, z: 3.7, yaw: 180)
        let features = Self.bases(["a"], from: 1) + [fireplace] + Self.bases(["b"], from: 2.2)
        #expect(members(features) == [["a"], ["b"]])
    }

    @Test func aBackLiesOnAWallNearItAndParallelToIt() {
        func walls(z: Double, yaw: Double) -> [String] {
            find([Self.feature("a", x: 2, z: z, yaw: yaw)]).flatMap(\.wallIDs)
        }
        #expect(walls(z: 3.7 - CabinetRuns.wallTolerance, yaw: 180) == ["bottom"])
        #expect(walls(z: 3.7 - 0.12, yaw: 180).isEmpty)
        #expect(walls(z: 3.7, yaw: 183) == ["bottom"])
        #expect(walls(z: 3.7, yaw: 190).isEmpty)
        // Its side is on the wall, not its back.
        #expect(walls(z: 3.7, yaw: 90).isEmpty)
    }

    @Test func aBackNearTwoWallsLiesOnTheNearerThenTheEarlier() {
        let walls = [
            Wall(id: "far", start: Vec2(x: 0, z: 0.05), end: Vec2(x: 4, z: 0.05), height: 2.5),
            Wall(id: "near", start: Vec2(x: 0, z: 0), end: Vec2(x: 4, z: 0), height: 2.5),
            Wall(id: "same", start: Vec2(x: 0, z: 0), end: Vec2(x: 4, z: 0), height: 2.5),
        ]
        let cabinet = Self.feature("a", x: 2, z: 0.3)
        #expect(CabinetRuns.find(among: [cabinet], walls: walls).map(\.wallIDs) == [["near"]])
    }

    @Test func shufflingTheFeaturesChangesNothing() {
        let features =
            Self.bases(["c", "a", "b"], from: 1) + Self.bases(["e"], from: 4)
            + [
                Self.hung("h1", x: 1), Self.hung("h2", x: 1.6), Self.hung("h3", x: 3.4, width: 0.5),
                Self.feature("left", x: 0.3, z: 3.7, yaw: 90), Self.feature("free-2", x: 2.5, z: 1.5),
                Self.feature("free-1", x: 3.1, z: 1.5), Self.feature("island", .island, x: 2.5, z: 2.3),
            ]
        let expected = find(features)
        #expect(expected.map(\.id) == expected.map(\.id).sorted())
        #expect(expected.flatMap(\.memberIDs).sorted() == features.map(\.id).sorted())
        var generator = SeededGenerator(seed: 7)
        for _ in 0..<50 {
            #expect(find(features.shuffled(using: &generator)) == expected)
        }
    }

    /// The fixture's cabinets are one run and its island another (decision 1367).
    @Test func theFixturesRunsAreFound() throws {
        let runs = CabinetRuns.find(in: try fixtureCatalog.room("dining-cabinets"))
        #expect(runs.map(\.id) == ["run:baseCabinet-1", "run:island-1"])
        #expect(runs[0].memberIDs.count == 8 && runs[0].memberIDs.contains("tallCabinet-1"))
        #expect(runs[0].wallIDs == ["wall-1"])
        #expect(close(runs[0].length, 3))
    }

    @Test func aRoomWithoutCabinetryHasNoRuns() {
        #expect(CabinetRuns.find(in: Samples.room).isEmpty)
        #expect(CabinetRuns.run(of: "nothing", in: Samples.room) == nil)
    }

    @Test func aFeaturesRunIsFoundInItsRoom() {
        var room = Samples.room
        room.walls = Self.walls
        room.fixedFeatures = Self.bases(["a", "b"], from: 1) + Self.bases(["c"], from: 4)
        #expect(CabinetRuns.run(of: "b", in: room)?.id == "run:a")
        #expect(CabinetRuns.run(of: "c", in: room)?.id == "run:c")
        #expect(CabinetRuns.run(of: "d", in: room) == nil)
    }
}
