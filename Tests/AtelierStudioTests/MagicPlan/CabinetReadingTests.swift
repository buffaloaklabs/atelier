import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// How a MagicPlan cabinet is read as a fixed feature (decision 1372), over made-up plans.
struct CabinetReadingTests {
    private typealias Furniture = SyntheticMagicPlanExport.FurnitureSpec

    /// A 5 × 4 m room at (2, 3) on its floor.
    private func reading(
        _ furniture: [Furniture], ceiling: Double = 2.5, rotation: Double = 0, names: SymbolNames = .none
    ) throws -> (reading: FeatureReading, room: Room) {
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, floorName: "Made-up Floor",
                rooms: [
                    .init(
                        type: "Kitchen", label: "Made-up Kitchen", origin: Vec2(x: 2, z: 3), rotation: rotation,
                        points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)],
                        ceilingHeight: ceiling, furniture: furniture)
                ])
        ])
        let data = Data(export.planXML().utf8)
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms[0].extracted.room
        let reading = FeatureReading.read(
            planXML: data, floor: "Made-up Floor", room: "Made-up Kitchen", found: found, names: names)
        try expectPlacedProposalsValidate(reading, in: found)
        return (reading, found)
    }

    /// Every placed proposal, all in one room, validates (decision 1362).
    private func expectPlacedProposalsValidate(_ reading: FeatureReading, in room: Room) throws {
        var room = room
        room.fixedFeatures = reading.proposals.filter { $0.placement == .placed }.enumerated().map { index, proposal in
            var feature = proposal.feature
            feature.id = "feature-\(index + 1)"
            return feature
        }
        room.schemaVersion = room.lowestSchemaVersion
        #expect(room.normalized().issues.isEmpty)
    }

    private func base(
        at center: Vec2, angle: Double = .pi, width: Double = 0.6, height: Double? = 0.9, uid: String? = nil
    ) -> Furniture {
        .plain("basecabinet15.us", width: width, depth: 0.6, height: height, at: center, angle: angle, uid: uid)
    }

    private func isClose(_ a: Vec2, _ b: Vec2, _ tolerance: Double = 1e-6) -> Bool { a.distance(to: b) <= tolerance }

    /// The room's wall whose inside faces `inward`: (0, 1) is the wall at z = 0, (-1, 0) the one at x = 5.
    private func wall(facing inward: Vec2, in room: Room) throws -> Wall {
        try #require(room.walls.first { isClose($0.inwardNormal, inward) })
    }

    // MARK: What is recommended

    @Test func aStemMatchedCabinetIsRecommended() throws {
        let proposal = try #require(try reading([base(at: Vec2(x: 2, z: 0.3))]).reading.proposals.first)
        #expect(proposal.feature.kind == .baseCabinet && proposal.placement == .placed)
        #expect(!proposal.isExact && !proposal.matchedByName && proposal.isRecommended)
        #expect(proposal.feature.blocksFloor && proposal.feature.elevation == nil)
        #expect(proposal.feature.origin == .detected && proposal.slid == nil)
    }

    @Test func aStemMatchedRadiatorIsStillNot() throws {
        let radiator = Furniture.plain("radiator2", width: 1, depth: 0.2, at: Vec2(x: 2, z: 0.1))
        let proposal = try #require(try reading([radiator]).reading.proposals.first)
        #expect(proposal.placement == .placed && !proposal.isRecommended)
    }

    @Test func everyProposalStartsUncheckedWhilePositionIsUnconfirmed() throws {
        let (reading, _) = try reading([
            base(at: Vec2(x: 2, z: 0.3)), .plain("wallcabinet", width: 0.6, depth: 0.3, at: Vec2(x: 2, z: 0.15)),
            .plain("islandkitchen", width: 1.5, depth: 0.9, at: Vec2(x: 2.5, z: 2)),
            .plain("fireplace", width: 1, depth: 0.4, at: Vec2(x: 2.5, z: 3.8)),
        ])
        #expect(!FeatureReading.positionConfirmed)
        #expect(reading.proposals.count == 4)
        #expect(reading.proposals.allSatisfy { $0.isRecommended && !$0.isCheckedByDefault })
    }

    // MARK: Where it lands

    /// A position and an angle are in the floor's axes already, whatever the room's `rotation` (decision 1840).
    @Test(arguments: [0, 0.5, 1.5708, .pi, -0.7])
    func aRoomsRotationMovesNothing(rotation: Double) throws {
        let (reading, room) = try reading(
            [
                base(at: Vec2(x: 1.5, z: 0.3), angle: .pi),
                .plain("islandkitchen", width: 1.2, depth: 0.6, height: 0.9, at: Vec2(x: 2.5, z: 2), angle: 0.3),
            ], rotation: rotation)
        let cabinet = reading.proposals[0].feature.footprint
        #expect(reading.proposals.map(\.placement) == [.placed, .placed])
        #expect(isClose(cabinet.center, Vec2(x: 1.5, z: 0.3), 1e-3))
        let near = try wall(facing: Vec2(x: 0, z: 1), in: room)
        #expect(near.segment.distance(to: cabinet.backEdge.midpoint) < 1e-6)
        let island = reading.proposals[1].feature.footprint
        #expect(isClose(island.center, Vec2(x: 2.5, z: 2), 1e-3))
        #expect(isClose(island.right, Vec2(x: -cos(0.3), z: -sin(0.3)), 1e-3))
    }

    /// A made-up kitchen turned half around, with a run on the far wall and a row standing free of the near one: both
    /// face into the room.
    @Test func aRowClearOfTheWallsFacesTheRunAcrossFromIt() throws {
        let (reading, _) = try reading(
            [
                base(at: Vec2(x: 1.5, z: 0.3), angle: .pi, uid: "mu-run"),
                base(at: Vec2(x: 1.5, z: 3), angle: 0, uid: "mu-row"),
            ], rotation: .pi)
        #expect(isClose(reading.proposals[0].feature.footprint.forward, Vec2(x: 0, z: 1), 1e-3))
        #expect(isClose(reading.proposals[1].feature.footprint.forward, Vec2(x: 0, z: -1), 1e-3))
        #expect(isClose(reading.proposals[1].feature.footprint.center, Vec2(x: 1.5, z: 3), 1e-3))
    }

    /// Two rooms of one floor turned differently: each one's furniture is read from its own origin.
    @Test func twoTurnedRoomsOfOneFloorAreEachReadUnderTheirOwn() throws {
        let rotations = [0.5, -1.2]
        let rooms = rotations.enumerated().map { index, rotation in
            return SyntheticMagicPlanExport.RoomSpec(
                type: "Kitchen", label: "Made-up Kitchen \(index + 1)", origin: Vec2(x: 2 + 8 * Double(index), z: 3),
                rotation: rotation,
                points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)], ceilingHeight: 2.5,
                furniture: [
                    .plain(
                        "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 1.5, z: 0.3),
                        angle: .pi, uid: "mu-base-\(index)"),
                    .plain(
                        "islandkitchen", width: 1.2, depth: 0.6, height: 0.9, at: Vec2(x: 2.5, z: 2),
                        angle: 0.3, uid: "mu-island-\(index)"),
                ])
        }
        let export = SyntheticMagicPlanExport(floors: [.init(floorType: 0, floorName: "Made-up Floor", rooms: rooms)])
        let data = Data(export.planXML().utf8)
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms
        #expect(found.count == 2)
        for (index, reading) in FeatureReading.read(planXML: data, rooms: found).enumerated() {
            let room = found[index].extracted.room
            #expect(reading.proposals.map(\.id) == ["mu-base-\(index)", "mu-island-\(index)"])
            #expect(reading.proposals.map(\.placement) == [.placed, .placed])
            let cabinet = reading.proposals[0].feature.footprint
            #expect(isClose(cabinet.center, Vec2(x: 1.5, z: 0.3), 1e-3))
            let near = try wall(facing: Vec2(x: 0, z: 1), in: room)
            #expect(near.segment.distance(to: cabinet.backEdge.midpoint) < 1e-6)
            let island = reading.proposals[1].feature.footprint
            #expect(isClose(island.center, Vec2(x: 2.5, z: 2), 1e-3))
            #expect(isClose(island.right, Vec2(x: -cos(0.3), z: -sin(0.3)), 1e-3))
        }
    }

    /// A counter drawn as a slab 5 cm thick stands as high as a counter does (decision 1842).
    @Test func aCounterSlabStandsAtCounterHeight() throws {
        let (reading, _) = try reading([
            base(at: Vec2(x: 2, z: 0.3), width: 2, height: 0.05),
            base(at: Vec2(x: 4, z: 0.3), height: 0.5),
        ])
        let typical = FeatureDefaults.height(of: .baseCabinet, ceiling: 2.5)
        #expect(reading.proposals.map(\.feature.height) == [typical, 0.5])
        #expect(reading.proposals.map(\.feature.origin) == [.inferred, .detected])
    }

    @Test func aCabinetIsTurnedToBackOntoItsWall() throws {
        let (reading, room) = try reading([
            base(at: Vec2(x: 2, z: 0.35), angle: 3.1), base(at: Vec2(x: 4.66, z: 2), angle: 0.05),
            .plain("wallcabinet", width: 0.8, depth: 0.3, at: Vec2(x: 2, z: 3.8), angle: 0),
        ])
        for (proposal, inward) in zip(reading.proposals, [Vec2(x: 0, z: 1), Vec2(x: -1, z: 0), Vec2(x: 0, z: -1)]) {
            let box = proposal.feature.footprint
            let wall = try wall(facing: inward, in: room)
            #expect(wall.segment.distance(to: box.backEdge.midpoint) < 1e-6)
            #expect(isClose(box.forward, inward))
            #expect(proposal.placement == .placed && proposal.slid == nil)
        }
    }

    @Test func aCabinetAwayFromEveryWallStaysWhereItIs() throws {
        let proposal = try #require(
            try reading([base(at: Vec2(x: 2, z: 0.45), angle: 1.5708)]).reading.proposals.first)
        #expect(isClose(proposal.feature.footprint.center, Vec2(x: 2, z: 0.45)))
        #expect(abs(proposal.feature.footprint.yawDegrees - 90) < 0.01)
    }

    @Test func anIslandKeepsTheFilesAngle() throws {
        // Its edge is 0.05 m from the wall, where a cabinet would be backed onto it.
        let island = Furniture.plain("kitchenisland", width: 1.2, depth: 0.6, at: Vec2(x: 2, z: 0.65), angle: 1.5708)
        let proposal = try #require(try reading([island]).reading.proposals.first)
        #expect(proposal.feature.kind == .island && proposal.placement == .placed)
        #expect(abs(proposal.feature.footprint.yawDegrees - 90) < 0.01)
        #expect(isClose(proposal.feature.footprint.center, Vec2(x: 2, z: 0.65)))
    }

    @Test func aCornerCabinetTakesOneWallEveryTime() throws {
        let corner = Vec2(x: 0.45, z: 0.3)
        let furniture = [
            // Along the wall at z = 0, a few degrees off it.
            base(at: corner, angle: 0.03, width: 0.9, uid: "mu-a"),
            // Along the wall at x = 5.
            base(at: Vec2(x: 4.7, z: 0.45), angle: 1.5708, width: 0.9, uid: "mu-b"),
            // Turned 45°, as near one wall as the other: the lower wall index.
            .plain(
                "basecabinet15.us", width: 0.4, depth: 0.4, height: 0.9, at: Vec2(x: 0.2828, z: 3.7172), angle: 0.7854,
                uid: "mu-c"),
            // The same, too deep for its back to reach either wall once turned: it stays across the corner.
            base(at: Vec2(x: 4.5757, z: 3.5757), angle: 0.7854, uid: "mu-d"),
        ]
        let (forward, room) = try reading(furniture)
        let (backward, _) = try reading(furniture.reversed())
        for proposal in forward.proposals {
            #expect(backward.proposals.first { $0.id == proposal.id }?.feature == proposal.feature)
        }
        #expect(forward.proposals.allSatisfy { $0.placement == .placed })
        #expect(isClose(forward.proposals[0].feature.footprint.forward, Vec2(x: 0, z: 1)))
        #expect(isClose(forward.proposals[1].feature.footprint.forward, Vec2(x: -1, z: 0)))
        let first = try #require(
            room.walls.first { abs($0.inwardNormal.x - 1) < 1e-6 || abs($0.inwardNormal.z + 1) < 1e-6 })
        #expect(isClose(forward.proposals[2].feature.footprint.forward, first.inwardNormal))
        #expect(abs(forward.proposals[3].feature.footprint.yawDegrees - 135) < 0.01)
    }

    @Test func aCabinetTwoCentimetersThroughTheWallIsSlidIn() throws {
        let (reading, room) = try reading([
            base(at: Vec2(x: 2, z: 0.28)),  // its back
            base(at: Vec2(x: 0.28, z: 3.7)),  // its side, its back on another wall
            .plain("islandkitchen", width: 1.2, depth: 0.6, at: Vec2(x: 2, z: 0.28)),
        ])
        #expect(reading.proposals.map(\.placement) == [.placed, .placed, .placed])
        for proposal in reading.proposals { #expect(abs((proposal.slid ?? 0) - 0.02) < 1e-6) }
        #expect(isClose(reading.proposals[0].feature.footprint.center, Vec2(x: 2, z: 0.3)))
        #expect(isClose(reading.proposals[1].feature.footprint.center, Vec2(x: 0.3, z: 3.7)))
        #expect(isClose(reading.proposals[2].feature.footprint.center, Vec2(x: 2, z: 0.3)))
        let outline = room.outlinePolygon
        for proposal in reading.proposals {
            #expect(outline.contains(proposal.feature.footprint.shape, tolerance: 1e-6))
        }
    }

    @Test func aCabinetSixCentimetersThroughIsOutside() throws {
        let (reading, _) = try reading([
            base(at: Vec2(x: 2, z: 0.24)), base(at: Vec2(x: 0.24, z: 3.7)),
            .plain("islandkitchen", width: 1.2, depth: 0.6, at: Vec2(x: 2, z: 0.24)),
        ])
        #expect(reading.proposals.map(\.placement) == [.outsideRoom, .outsideRoom, .outsideRoom])
        #expect(reading.proposals.allSatisfy { $0.slid == nil && !$0.isRecommended })
        #expect(isClose(reading.proposals[0].feature.footprint.center, Vec2(x: 2, z: 0.24)))
    }

    /// A peninsula stands end-on to its wall: turned, its back would be far into the room.
    @Test func aPeninsulaIsNotSwungIntoTheRoom() throws {
        let proposal = try #require(
            try reading([base(at: Vec2(x: 0.93, z: 2), width: 1.8)]).reading.proposals.first)
        #expect(proposal.placement == .placed && proposal.slid == nil)
        let expected = OrientedBox(center: Vec2(x: 0.93, z: 2), width: 1.8, depth: 0.6, yawDegrees: 0)
        #expect(zip(proposal.feature.footprint.corners, expected.corners).allSatisfy { isClose($0, $1, 1e-3) })
    }

    /// At a run's end, nearer the side wall than its own: turned to the side wall, it would leave the room.
    @Test(arguments: [(0.3, Vec2(x: 0.16, z: 0.35)), (0.8, Vec2(x: 0.4, z: 0.33))])
    func aCabinetAtARunsEndBacksOntoItsOwnWall(width: Double, center: Vec2) throws {
        let proposal = try #require(try reading([base(at: center, width: width)]).reading.proposals.first)
        #expect(proposal.placement == .placed && proposal.slid == nil)
        let expected = OrientedBox(center: Vec2(x: center.x, z: 0.3), width: width, depth: 0.6, yawDegrees: 0)
        #expect(zip(proposal.feature.footprint.corners, expected.corners).allSatisfy { isClose($0, $1) })
    }

    @Test func aCabinetPastBothWallsOfACornerIsSlidFromBoth() throws {
        func island(_ center: Vec2) -> Furniture { .plain("islandkitchen", width: 1.2, depth: 0.6, at: center) }
        let (reading, _) = try reading([
            island(Vec2(x: 0.57, z: 0.26)), base(at: Vec2(x: 4.74, z: 0.27)), island(Vec2(x: 0.54, z: 0.28)),
        ])
        #expect(reading.proposals.map(\.placement) == [.placed, .placed, .outsideRoom])
        #expect(isClose(reading.proposals[0].feature.footprint.center, Vec2(x: 0.6, z: 0.3)))
        #expect(isClose(reading.proposals[1].feature.footprint.center, Vec2(x: 4.7, z: 0.3)))
        for proposal in reading.proposals.prefix(2) { #expect(abs((proposal.slid ?? 0) - 0.05) < 1e-6) }
        #expect(reading.proposals[2].slid == nil)
    }

    /// Drawn too far through the wall it runs along, a narrow cabinet is not turned to the side wall instead.
    @Test func aCabinetSixCentimetersThroughInACornerIsOutside() throws {
        let proposal = try #require(
            try reading([base(at: Vec2(x: 0.25, z: 0.24), width: 0.5)]).reading.proposals.first)
        #expect(proposal.placement == .outsideRoom)
        #expect(isClose(proposal.feature.footprint.center, Vec2(x: 0.25, z: 0.24)))
        #expect(abs(remainder(proposal.feature.footprint.yawDegrees, 360)) < 0.01)
    }

    /// Its back is on its own wall and it runs too far through the side wall, whichever of the two is nearer: it is not
    /// turned a quarter turn to fit against the side wall.
    @Test(arguments: [
        OrientedBox(center: Vec2(x: 0.28, z: 0.3), width: 0.68, depth: 0.6, yawDegrees: 0),
        OrientedBox(center: Vec2(x: 0.28, z: 0.35), width: 0.68, depth: 0.6, yawDegrees: 0),
        OrientedBox(center: Vec2(x: 0.28, z: 0.27), width: 0.68, depth: 0.6, yawDegrees: 0),
        OrientedBox(center: Vec2(x: 4.7, z: 3.72), width: 0.68, depth: 0.6, yawDegrees: 270),
        OrientedBox(center: Vec2(x: 4.7, z: 0.28), width: 0.68, depth: 0.6, yawDegrees: 270),
    ])
    func aCabinetThroughTheSideWallIsOutside(box: OrientedBox) throws {
        let cabinet = Furniture.plain(
            "basecabinet15.us", width: box.width, depth: box.depth, height: 0.9, at: box.center,
            angle: (180 - box.yawDegrees) * .pi / 180)
        let proposal = try #require(try reading([cabinet]).reading.proposals.first)
        #expect(proposal.placement == .outsideRoom && proposal.slid == nil && !proposal.isRecommended)
        #expect(zip(proposal.feature.footprint.corners, box.corners).allSatisfy { isClose($0, $1, 1e-3) })
    }

    /// The same cabinet 5 cm through is slid in along its own wall.
    @Test func aCabinetFiveCentimetersThroughTheSideWallKeepsItsWall() throws {
        let proposal = try #require(
            try reading([base(at: Vec2(x: 0.29, z: 0.3), width: 0.68)]).reading.proposals.first)
        #expect(proposal.placement == .placed)
        let expected = OrientedBox(center: Vec2(x: 0.34, z: 0.3), width: 0.68, depth: 0.6, yawDegrees: 0)
        #expect(zip(proposal.feature.footprint.corners, expected.corners).allSatisfy { isClose($0, $1) })
    }

    // MARK: Heights

    @Test func aMissingHeightTakesTheKindsDefaultAndIsInferred() throws {
        let (reading, _) = try reading([
            base(at: Vec2(x: 2, z: 0.3), height: nil),
            .plain("islandkitchen", width: 1.2, depth: 0.6, at: Vec2(x: 2.5, z: 2)),
        ])
        #expect(reading.proposals.map(\.feature.height) == [0.914, 0.914])
        #expect(reading.proposals.allSatisfy { !$0.heightFromFile && $0.feature.origin == .inferred })
        #expect(FeatureDefaults.height(of: .tallCabinet, ceiling: 2.5) == 2.134)
        #expect(FeatureDefaults.height(of: .shelving, ceiling: 2.5) == 2.134)
        #expect(FeatureDefaults.height(of: .wallCabinet, ceiling: 2.5) == 0.762)
        #expect(FeatureDefaults.height(of: .tallCabinet, ceiling: 2.0) == 2.0)
    }

    @Test func aWallCabinetHangsAtTheDefaultAndIsInferred() throws {
        let (reading, _) = try reading([
            .plain("wallcabinet", width: 0.6, depth: 0.3, height: 0.9, at: Vec2(x: 2, z: 0.15)),
            .plain("cabinetwithhood", width: 0.6, depth: 0.3, at: Vec2(x: 3, z: 0.15)),
        ])
        #expect(reading.proposals.map(\.feature.kind) == [.wallCabinet, .wallCabinet])
        #expect(reading.proposals.map(\.feature.height) == [0.9, 0.762])
        #expect(reading.proposals.map(\.heightFromFile) == [true, false])
        #expect(reading.proposals.allSatisfy { $0.feature.elevation == 1.372 && !$0.feature.blocksFloor })
        #expect(reading.proposals.allSatisfy { $0.feature.isOverhead && $0.feature.origin == .inferred })
        #expect(reading.wallMounted == 0)
    }

    @Test func aWallCabinetNeverRisesAboveALowCeiling() throws {
        let (reading, _) = try reading(
            [
                .plain("wallcabinet", width: 0.6, depth: 0.3, height: 0.9, at: Vec2(x: 1, z: 0.15)),
                .plain("wallcabinet", width: 0.6, depth: 0.3, height: 9, at: Vec2(x: 2, z: 0.15)),
                .plain("wallcabinet", width: 0.6, depth: 0.3, height: 2, at: Vec2(x: 3, z: 0.15)),
            ], ceiling: 2.0)
        #expect(reading.proposals.allSatisfy { $0.placement == .placed })
        #expect(reading.proposals.map(\.heightFromFile) == [true, false, true])
        let elevations = reading.proposals.map { $0.feature.elevation ?? -1 }
        for (elevation, expected) in zip(elevations, [1.1, 1.238, 0]) { #expect(abs(elevation - expected) < 1e-9) }
    }

    @Test func aWallShelfIsHungShelving() throws {
        let shelf = Furniture.plain(
            "furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", width: 0.8, depth: 0.25, at: Vec2(x: 2, z: 0.125))
        let (reading, room) = try reading([shelf])
        let feature = try #require(reading.proposals.first).feature
        #expect(feature.kind == .shelving && feature.isOverhead)
        #expect(feature.height == 0.305 && feature.elevation == 1.372)
        #expect(reading.wallMounted == 0)
        #expect(CabinetRuns.find(among: [feature], walls: room.walls).count == 1)
    }

    // MARK: Identity

    @Test func aRepeatedUIDIsCarriedOnce() throws {
        let (reading, _) = try reading([
            base(at: Vec2(x: 1, z: 0.3), uid: "mu-1"), base(at: Vec2(x: 2, z: 0.3), uid: "mu-1"),
            base(at: Vec2(x: 3, z: 0.3), uid: " mu-1 "),
        ])
        #expect(reading.proposals.map(\.id) == ["mu-1", "mu-1#2", "mu-1#3"])
        #expect(reading.proposals.map(\.feature.sourceUID) == ["mu-1", nil, nil])
        #expect(reading.proposals.allSatisfy { $0.placement == .placed })
    }

    /// The one that is brought in carries the uid, so a later update finds it.
    @Test func aRepeatedUIDGoesToTheFirstPlaced() throws {
        let outside = Vec2(x: 2, z: -1)
        let (reading, _) = try reading([
            base(at: outside, uid: "mu-1"), base(at: Vec2(x: 2, z: 0.3), uid: "mu-1"),
            base(at: Vec2(x: 3, z: 0.3), uid: "mu-1"), base(at: outside, uid: "mu-2"), base(at: outside, uid: "mu-2"),
        ])
        #expect(reading.proposals.map(\.id) == ["mu-1", "mu-1#2", "mu-1#3", "mu-2", "mu-2#2"])
        #expect(reading.proposals.map(\.feature.sourceUID) == [nil, "mu-1", nil, "mu-2", nil])
    }

    @Test func aMadeUpIDIsNeverASourceUID() throws {
        let bare = Furniture(
            symbol: "basecabinet", symbolOnElement: true, symbolOnInstance: false, hasInstance: false, width: "0.6",
            depth: "0.6", x: "1", y: "0.3")
        var noUID = Furniture.plain("basecabinet", width: 0.6, depth: 0.6, at: Vec2(x: 2, z: 0.3))
        noUID.instanceHasUID = false
        var element = Furniture.plain("basecabinet", width: 0.6, depth: 0.6, at: Vec2(x: 3, z: 0.3))
        element.instanceHasUID = false
        element.elementHasUID = true
        let proposals = try reading([bare, noUID, element]).reading.proposals
        #expect(proposals.count == 3 && Set(proposals.map(\.id)).count == 3)
        #expect(proposals[0].id == "furniture-1")
        #expect(proposals.prefix(2).allSatisfy { $0.feature.sourceUID == nil })
        #expect(proposals[2].feature.sourceUID == proposals[2].id)
    }

    @Test func everyFurnitureUIDInTheRoomIsKept() throws {
        var both = Furniture.plain("basecabinet", width: 0.6, depth: 0.6, at: Vec2(x: 1, z: 0.3), uid: "mu-cabinet")
        both.elementHasUID = true
        let (reading, _) = try reading([
            both, .plain("sofa", width: 2, depth: 0.9, at: Vec2(x: 2, z: 2), uid: "mu-sofa"),
            .plain("madeupplinth", width: 1, depth: 1, uid: "mu-unknown"),
            // Never a proposal: no type, and a cabinet with no width.
            Furniture(symbol: nil, width: "0.5", depth: "0.5", uid: "mu-untyped"),
            Furniture(symbol: "basecabinet", width: "nan", depth: "0.5", uid: "mu-unsized"),
        ])
        #expect(reading.proposals.map(\.id) == ["mu-cabinet"])
        #expect(
            reading.furnitureUIDs.isSuperset(of: ["mu-cabinet", "mu-sofa", "mu-unknown", "mu-untyped", "mu-unsized"]))
        // The cabinet's element has a uid of its own beside its instance's.
        #expect(reading.furnitureUIDs.count == 6)
        #expect(FeatureReading.none.furnitureUIDs.isEmpty)
    }

    @Test func aSymbolNamedOnlyByItsCatalogNameIsProposed() throws {
        let symbol = "furniture-00000000-0000-4000-8000-00000000000a"
        let furniture = [Furniture.plain(symbol, width: 0.6, depth: 0.3, at: Vec2(x: 2, z: 0.15))]
        let unnamed = try reading(furniture).reading
        #expect(unnamed.proposals.isEmpty && unnamed.others == 1)
        let named = try reading(furniture, names: SymbolNames([symbol: "Wall Cabinet 30\""])).reading
        let proposal = try #require(named.proposals.first)
        #expect(proposal.feature.kind == .wallCabinet && proposal.words == "Wall cabinet")
        #expect(proposal.matchedByName && !proposal.isExact && proposal.isRecommended)
        #expect(named.others == 0)
        let stove = try reading(furniture, names: SymbolNames([symbol: "Gas stove"])).reading
        #expect(stove.proposals.isEmpty && stove.others == 1)
    }

    /// MagicPlan numbers its cabinets by size, so a stem match says nothing of one; a catalog name does.
    @Test func onlyACatalogNameOrAnotherKindIsNotedAsMatchedByName() throws {
        let symbol = "furniture-00000000-0000-4000-8000-00000000000a"
        let (reading, _) = try reading(
            [
                base(at: Vec2(x: 1, z: 0.3)), .plain(symbol, width: 0.6, depth: 0.3, at: Vec2(x: 2, z: 0.15)),
                .plain("radiator2", width: 1, depth: 0.2, at: Vec2(x: 3, z: 0.1)),
                .plain("basecabinet", width: 0.6, depth: 0.6, at: Vec2(x: 4, z: 0.3)),
            ], names: SymbolNames([symbol: "Wall Cabinet 30\""]))
        #expect(
            reading.proposals.map { RoomUpdateText.matchNote($0) } == [nil, "matched by name", "matched by name", nil])
    }

    @Test func aRoomUpdateReadsTheHousesNames() throws {
        let made = try UpdateTestHouse.make(layouts: false)
        defer { made.remove() }
        // The after plan's radiator renamed to a symbol only the names file knows.
        let symbol = "furniture-00000000-0000-4000-8000-00000000000b"
        let data = try #require(made.library.planXML(of: made.afterRecord.id))
        let plan = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"radiator\"", with: "\"\(symbol)\"")
        try Data(#"{"\#(symbol)": "Base Cabinet 15\""}"#.utf8)
            .write(to: made.house.url.appending(path: "imports/symbol-names.json"))
        let review = try RoomUpdater.review(
            record: made.afterRecord, match: RoomUpdateMatch(foundIndex: 0, slug: made.slug, how: .sourceUID),
            house: made.house, checkingLayouts: false, planXML: Data(plan.utf8))
        #expect(review.plan.proposals.contains { $0.symbol == symbol && $0.matchedByName })
    }
}
