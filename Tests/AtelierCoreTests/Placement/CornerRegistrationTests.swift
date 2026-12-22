import Foundation
import Testing

@testable import AtelierCore

/// A piece's pose from pinches on the floor, and the fill (decision 1296).
struct CornerRegistrationTests {
    @Test func twoCornersRecoverThePose() throws {
        let target = try sofaTarget()  // 2.2 × 0.95 at (1.8, 4.405), yaw 180
        for pair in [
            CornerPair(first: 0, second: 1), CornerPair(first: 1, second: 2), CornerPair(first: 2, second: 3),
            CornerPair(first: 3, second: 0),
        ] {
            let real = PlacementPose(center: Vec2(x: 2.4, z: 3.1), yawDegrees: 137)
            let points = CornerRegistration.corners(pair, of: real, size: target.size, fallbackYaw: 0)
            let found = try CornerRegistration.pose(from: points, method: .twoCorners, pair: pair, target: target)
            #expect(isClose(found.pose.center, real.center, within: 1e-9))
            #expect(isClose(found.pose.yawDegrees ?? .nan, 137, within: 1e-9))
            #expect(!found.needsCheck && !found.orderInDoubt)
            #expect(isClose(found.lengthDifference ?? .nan, 0, within: 1e-9))
            #expect(found.tiltPrecisionDegrees == nil)
        }
    }

    @Test func aWallBackedPieceTakesItsFrontCorners() throws {
        let room = try placementRoom()
        let target = try sofaTarget()
        #expect(target.wallID == "wall-2")
        #expect(CornerRegistration.pair(for: target, among: [target], in: room) == CornerPair(first: 0, second: 1))
    }

    @Test func anotherFloorPieceSteersThePair() throws {
        let room = try placementRoom()
        // In the middle of the room every corner is 1.535 m from its nearest wall, a tie the front pair would take.
        let table = placementItem("table", .coffeeTable, width: 1.2, depth: 0.6, x: 4.27 / 2, z: 4.88 / 2)
        // A stool 0.31 m in front of the table brings both front corners within 0.47 m of a footprint.
        let stool = placementItem("stool", .ottoman, width: 0.5, depth: 0.5, x: 4.27 / 2, z: 3.3)
        let targets = PlacementTargets.make(layout: try placementLayout([table, stool]), room: room, snaps: [])
        #expect(CornerRegistration.pair(for: targets[0], among: targets, in: room) == CornerPair(first: 2, second: 3))
        // A ceiling light over the same spot is no floor footprint and steers nothing.
        let light = placementItem(
            "light", .ceilingLight, width: 0.5, depth: 0.5, x: 4.27 / 2, z: 3.3, elevation: 2.3, mount: .surface)
        let withLight = PlacementTargets.make(layout: try placementLayout([table, light]), room: room, snaps: [])
        #expect(
            CornerRegistration.pair(for: withLight[0], among: withLight, in: room) == CornerPair(first: 0, second: 1))
    }

    @Test func aRugDoesNotSteerThePair() throws {
        let room = try placementRoom()
        // Backed 1 cm off wall-2 (z = 4.88): the back corners are 0.01 m from it, the front ones on the rug.
        let sofa = placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.395, yaw: 180)
        let rug = placementItem("rug", .rug, width: 2.4, depth: 1.8, height: 0.01, x: 1.8, z: 3.3)
        let targets = PlacementTargets.make(layout: try placementLayout([sofa, rug]), room: room, snaps: [])
        #expect(CornerRegistration.pair(for: targets[0], among: targets, in: room) == CornerPair(first: 0, second: 1))
    }

    @Test func aPieceInTheOpenTakesItsFrontEdgeOnATie() throws {
        let room = try placementRoom()
        let table = placementItem("table", .coffeeTable, width: 1.2, depth: 0.6, x: 4.27 / 2, z: 4.88 / 2)
        let targets = PlacementTargets.make(layout: try placementLayout([table]), room: room, snaps: [])
        #expect(CornerRegistration.pair(for: targets[0], among: targets, in: room) == CornerPair(first: 0, second: 1))
    }

    @Test func aPieceInTheOpenTakesThePairFarthestFromAWall() throws {
        let room = try placementRoom()
        // Near wall-3 (x = 4.27) facing +x: its front edge is 0.3 m from the wall, its back edge 1.5 m.
        let table = placementItem("table", .coffeeTable, width: 1.2, depth: 1.2, x: 3.37, z: 2.44, yaw: 90)
        let targets = PlacementTargets.make(layout: try placementLayout([table]), room: room, snaps: [])
        #expect(CornerRegistration.pair(for: targets[0], among: targets, in: room) == CornerPair(first: 2, second: 3))
    }

    @Test func reversedCornersAreFlagged() throws {
        let target = try sofaTarget()
        let pair = CornerPair(first: 0, second: 1)
        let front = CornerRegistration.corners(pair, of: target.pose, size: target.size, fallbackYaw: 0)
        let found = try CornerRegistration.pose(
            from: [front[1], front[0]], method: .twoCorners, pair: pair, target: target)
        #expect(found.orderInDoubt)
        #expect(!found.needsCheck)
        let inOrder = try CornerRegistration.pose(from: front, method: .twoCorners, pair: pair, target: target)
        #expect(!inOrder.orderInDoubt)
    }

    @Test func aDiagonalIsFlaggedByItsLength() throws {
        let target = try sofaTarget()
        let corners = target.pose.box(size: target.size, fallbackYaw: 0).corners
        let found = try CornerRegistration.pose(
            from: [corners[0], corners[2]], method: .twoCorners, pair: CornerPair(first: 0, second: 1),
            target: target)
        #expect(found.needsCheck)
        #expect((found.lengthDifference ?? 0) > 0)
    }

    @Test func aMismatchUnderTwoInchesPasses() throws {
        let target = try sofaTarget()
        let pair = CornerPair(first: 0, second: 1)
        let front = CornerRegistration.corners(pair, of: target.pose, size: target.size, fallbackYaw: 0)
        let along = (front[1] - front[0]).normalized
        let points = [front[0] - along * 0.02, front[1] + along * 0.02]
        let found = try CornerRegistration.pose(from: points, method: .twoCorners, pair: pair, target: target)
        #expect(isClose(found.lengthDifference ?? .nan, 0.04, within: 1e-9))
        #expect(!found.needsCheck)
        #expect(isClose(found.pose.center, target.pose.center, within: 1e-9))
    }

    @Test func pinchesTooCloseAreRefused() throws {
        let target = try sofaTarget()
        #expect(throws: TouchError.pointsTooClose) {
            try CornerRegistration.pose(
                from: [Vec2(x: 1, z: 1), Vec2(x: 1.03, z: 1)], method: .twoCorners,
                pair: CornerPair(first: 0, second: 1), target: target)
        }
        #expect(throws: TouchError.pointsTooClose) {
            try CornerRegistration.pose(
                from: [Vec2(x: 1, z: 1), Vec2(x: 1, z: 1.03)], method: .across,
                pair: CornerPair(first: 0, second: 1), target: target)
        }
    }

    @Test func nonFinitePinchesAreRefused() throws {
        let target = try sofaTarget()
        let pair = CornerPair(first: 0, second: 1)
        #expect(throws: TouchError.notFinite) {
            try CornerRegistration.pose(
                from: [Vec2(x: .nan, z: 1), Vec2(x: 2, z: 1)], method: .twoCorners, pair: pair, target: target)
        }
        #expect(throws: TouchError.notFinite) {
            try CornerRegistration.pose(
                from: [Vec2(x: 1, z: .infinity)], method: .base, pair: pair, target: target)
        }
    }

    @Test func theWrongCountIsRefused() throws {
        let target = try sofaTarget()
        let pair = CornerPair(first: 0, second: 1)
        let one = [Vec2(x: 1, z: 1)]
        let two = [Vec2(x: 1, z: 1), Vec2(x: 2, z: 1)]
        #expect(throws: TouchError.wrongCount) {
            try CornerRegistration.pose(from: one, method: .twoCorners, pair: pair, target: target)
        }
        #expect(throws: TouchError.wrongCount) {
            try CornerRegistration.pose(from: two, method: .base, pair: pair, target: target)
        }
        #expect(throws: TouchError.wrongCount) {
            try CornerRegistration.pose(from: [], method: .plumb, pair: pair, target: target)
        }
        // A wall piece's diagonal is Task 5's, not the floor's.
        #expect(throws: TouchError.wrongCount) {
            try CornerRegistration.pose(from: two, method: .diagonal, pair: pair, target: target)
        }
        // A pair that does not name two different corners has no edge to read.
        #expect(throws: TouchError.wrongCount) {
            try CornerRegistration.pose(
                from: two, method: .twoCorners, pair: CornerPair(first: 1, second: 1), target: target)
        }
        #expect(TouchMethod.twoCorners.pinchCount == 2)
        #expect(TouchMethod.across.pinchCount == 2)
        #expect(TouchMethod.diagonal.pinchCount == 2)
        #expect(TouchMethod.base.pinchCount == 1)
        #expect(TouchMethod.plumb.pinchCount == 1)
    }

    @Test func acrossGivesTheCenterAndNoYaw() throws {
        let room = try placementRoom()
        let table = placementItem("table", .coffeeTable, width: 0.9, depth: 0.9, x: 2, z: 2)
        let target = PlacementTargets.make(layout: try placementLayout([table]), room: room, snaps: [])[0]
        #expect(CornerRegistration.mayBeRound(target))
        let found = try CornerRegistration.pose(
            from: [Vec2(x: 1.5, z: 2.5), Vec2(x: 2.5, z: 2.5)], method: .across,
            pair: CornerPair(first: 0, second: 1), target: target)
        #expect(isClose(found.pose.center, Vec2(x: 2, z: 2.5)))
        #expect(found.pose.yawDegrees == nil)
        #expect(isClose(found.lengthDifference ?? .nan, 0.1))
        #expect(found.needsCheck)
        #expect(!found.orderInDoubt)
    }

    @Test func onlyANearlySquareFloorOrSurfacePieceMayBeRound() throws {
        let room = try placementRoom()
        let items = [
            placementItem("round", .sideTable, width: 0.5, depth: 0.509, x: 1, z: 1),
            placementItem("oblong", .sideTable, width: 0.5, depth: 0.52, x: 2, z: 1),
            placementItem("light", .ceilingLight, width: 0.4, depth: 0.4, x: 2, z: 2, elevation: 2.3, mount: .surface),
            placementItem("plate", .wallArt, width: 0.4, depth: 0.4, x: 2, z: 0.2, elevation: 1.2, mount: .wall),
        ]
        let targets = PlacementTargets.make(layout: try placementLayout(items), room: room, snaps: [])
        #expect(targets.map(CornerRegistration.mayBeRound) == [true, false, false, false])
    }

    /// One wide enough for its rim to be out of tolerance may be read across too.
    @Test func aSquareLampOrPlantKeepsItsOnePinch() throws {
        let room = try placementRoom()
        let items = [
            placementItem("lamp", .floorLamp, width: 0.4, depth: 0.4, height: 1.6, x: 0.5, z: 0.5),
            placementItem("plant", .plant, width: 0.5, depth: 0.5, x: 0.5, z: 4.3),
            placementItem("side-table", .sideTable, width: 0.5, depth: 0.5, x: 3.5, z: 3.5),
            placementItem(
                "table-lamp", .tableLamp, width: 0.3, depth: 0.3, x: 3.5, z: 3.5, elevation: 0.6, mount: .surface),
            // Its rim is 2″ from its middle, and a wide one that is not round.
            placementItem("slim-plant", .plant, width: 0.1, depth: 0.1, x: 0.5, z: 3),
            placementItem("trough", .plant, width: 0.9, depth: 0.3, x: 2, z: 3),
        ]
        let targets = PlacementTargets.make(layout: try placementLayout(items), room: room, snaps: [])
        #expect(targets.map(CornerRegistration.mayBeRound) == [true, true, true, false, false, false])
        #expect(
            targets.map(CornerRegistration.method) == [.base, .base, .twoCorners, .base, .base, .base])
    }

    @Test func basePinchIsTheCenter() throws {
        let room = try placementRoom()
        let lamp = placementItem("lamp", .floorLamp, width: 0.4, depth: 0.4, height: 1.6, x: 0.5, z: 0.5)
        let target = PlacementTargets.make(layout: try placementLayout([lamp]), room: room, snaps: [])[0]
        let found = try CornerRegistration.pose(
            from: [Vec2(x: 0.6, z: 0.45)], method: .base, pair: CornerPair(first: 0, second: 1), target: target)
        #expect(found.pose == PlacementPose(center: Vec2(x: 0.6, z: 0.45)))
        #expect(found.lengthDifference == nil && !found.needsCheck && !found.orderInDoubt)
    }

    @Test func plumbPinchIsTheCenter() throws {
        let room = try placementRoom()
        let light = placementItem(
            "light", .ceilingLight, width: 0.4, depth: 0.4, height: 0.2, x: 2.1, z: 2.4, elevation: 2.3,
            mount: .surface)
        let target = PlacementTargets.make(layout: try placementLayout([light]), room: room, snaps: [])[0]
        let found = try CornerRegistration.pose(
            from: [Vec2(x: 2.0, z: 2.5)], method: .plumb, pair: CornerPair(first: 0, second: 1), target: target)
        #expect(found.pose == PlacementPose(center: Vec2(x: 2.0, z: 2.5)))
        #expect(found.lengthDifference == nil && !found.needsCheck && !found.orderInDoubt)
    }

    @Test func theMethodFollowsTheClassAndKind() throws {
        let room = try placementRoom()
        let items = [
            placementItem("light", .ceilingLight, width: 0.4, depth: 0.4, x: 2, z: 2, elevation: 2.3, mount: .surface),
            placementItem("art", .wallArt, width: 0.8, depth: 0.04, x: 2, z: 0.02, elevation: 1.2, mount: .wall),
            placementItem("floor-lamp", .floorLamp, width: 0.4, depth: 0.4, x: 0.5, z: 0.5),
            placementItem("side-table", .sideTable, width: 0.5, depth: 0.5, x: 3.5, z: 3.5),
            placementItem(
                "table-lamp", .tableLamp, width: 0.3, depth: 0.3, x: 3.5, z: 3.5, elevation: 0.6, mount: .surface),
            placementItem("plant", .plant, width: 0.5, depth: 0.5, x: 0.5, z: 4.3),
            placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 180),
            placementItem("stand", .tvStand, width: 1.6, depth: 0.45, x: 2, z: 0.225),
            placementItem("tv", .tv, width: 1.2, depth: 0.08, x: 2, z: 0.225, elevation: 0.55, mount: .surface),
        ]
        let targets = PlacementTargets.make(layout: try placementLayout(items), room: room, snaps: [])
        let methods = Dictionary(uniqueKeysWithValues: targets.map { ($0.itemID, CornerRegistration.method(for: $0)) })
        #expect(methods["light"] == .plumb)
        #expect(methods["art"] == .diagonal)
        #expect(methods["floor-lamp"] == .base)
        #expect(methods["table-lamp"] == .base)
        #expect(methods["plant"] == .base)
        #expect(methods["sofa"] == .twoCorners)
        #expect(methods["tv"] == .twoCorners)
        #expect(targets.first { $0.itemID == "tv" }?.placementClass == .surface)
    }

    @Test func fillIsTheOverlapOverTheTarget() {
        let target = OrientedBox(center: Vec2(x: 2, z: 2), width: 2, depth: 1, yawDegrees: 0)
        let moved = OrientedBox(center: Vec2(x: 2.5, z: 2), width: 2, depth: 1, yawDegrees: 0)
        #expect(isClose(PlacementFill.fraction(target: target, measured: moved), 0.75))
        #expect(isClose(PlacementFill.covered(target: target, measured: moved).area, 1.5))
        #expect(isClose(PlacementFill.fraction(target: target, measured: target), 1))
        let apart = OrientedBox(center: Vec2(x: 6, z: 2), width: 2, depth: 1, yawDegrees: 0)
        #expect(PlacementFill.fraction(target: target, measured: apart) == 0)
        let flat = OrientedBox(center: Vec2(x: 2, z: 2), width: 0, depth: 1, yawDegrees: 0)
        #expect(PlacementFill.fraction(target: flat, measured: target) == 0)
        // A turned square inside a larger box covers its own area.
        let turned = OrientedBox(center: Vec2(x: 2, z: 2), width: 0.5, depth: 0.5, yawDegrees: 45)
        #expect(isClose(PlacementFill.fraction(target: turned, measured: target), 1))
        // A box with a non-finite part covers nothing, and its fill is 0.
        let lost = OrientedBox(center: Vec2(x: .nan, z: 2), width: 2, depth: 1, yawDegrees: 0)
        #expect(PlacementFill.covered(target: target, measured: lost).vertices.isEmpty)
        #expect(PlacementFill.covered(target: lost, measured: target).vertices.isEmpty)
        #expect(PlacementFill.fraction(target: target, measured: lost) == 0)
        let spun = OrientedBox(center: Vec2(x: 2, z: 2), width: 2, depth: 1, yawDegrees: .infinity)
        #expect(PlacementFill.covered(target: target, measured: spun).vertices.isEmpty)
    }

    /// The sofa backed onto wall-2 in `placementRoom()`, with no snaps.
    private func sofaTarget() throws -> PlacementTarget {
        let room = try placementRoom()
        let sofa = placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 180)
        return try #require(PlacementTargets.make(layout: try placementLayout([sofa]), room: room, snaps: []).first)
    }
}
