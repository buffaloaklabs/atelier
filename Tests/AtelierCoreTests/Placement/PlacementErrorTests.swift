import AtelierCore
import Foundation
import Testing

/// A placement's error from the design's pose: slide and turn target minus measured, symmetry, rise and tilt
/// (decisions 1290 to 1292).
struct PlacementErrorTests {
    @Test func slideAndTurnAreTargetMinusMeasured() {
        let error = PlacementError.between(
            target: PlacementPose(center: Vec2(x: 2, z: 2), yawDegrees: 0),
            measured: PlacementPose(center: Vec2(x: 2.2, z: 2.1), yawDegrees: 350))
        #expect(isClose(error.slide, Vec2(x: -0.2, z: -0.1)))
        #expect(isClose(error.turnDegrees ?? .nan, 10))
        let parts = error.components(facing: Vec2(x: 0, z: -1))
        #expect(isClose(parts.right, -0.2) && isClose(parts.away, 0.1))
    }

    @Test func componentsNormalizeTheFacing() {
        let error = PlacementError(slide: Vec2(x: -0.2, z: -0.1))
        let parts = error.components(facing: Vec2(x: 0, z: -5))
        #expect(isClose(parts.right, -0.2) && isClose(parts.away, 0.1))
        let none = error.components(facing: Vec2(x: 0, z: 0))
        #expect(none.right == 0 && none.away == 0)
    }

    @Test func theTurnGoesTheShorterWay() {
        #expect(isClose(turn(target: 10, measured: 350) ?? .nan, 20))
        #expect(isClose(turn(target: 350, measured: 10) ?? .nan, -20))
        #expect(isClose(abs(turn(target: 0, measured: 180) ?? .nan), 180))
    }

    @Test func symmetryResolvesToTheNearestCandidate() {
        #expect(isClose(turn(target: 0, measured: 178, symmetry: .halfTurn) ?? .nan, 2))
        #expect(isClose(turn(target: 0, measured: 91, symmetry: .quarterTurn) ?? .nan, -1))
        #expect(turn(target: 0, measured: 91, symmetry: .any) == nil)
    }

    @Test func aPoseWithoutAYawHasNoTurn() {
        let withYaw = PlacementPose(center: Vec2(x: 1, z: 1), yawDegrees: 90)
        let without = PlacementPose(center: Vec2(x: 1.1, z: 1))
        #expect(PlacementError.between(target: withYaw, measured: without).turnDegrees == nil)
        #expect(PlacementError.between(target: without, measured: withYaw).turnDegrees == nil)
        #expect(isClose(PlacementError.between(target: withYaw, measured: without).distance, 0.1))
    }

    @Test func riseAndTiltAreTargetMinusMeasured() {
        let error = PlacementError.between(
            target: PlacementPose(center: Vec2(x: 1, z: 0), yawDegrees: 0, elevation: 1.3, tiltDegrees: 0),
            measured: PlacementPose(center: Vec2(x: 1, z: 0), yawDegrees: 0, elevation: 1.2238, tiltDegrees: 3))
        #expect(isClose(error.rise ?? .nan, 0.0762))
        #expect(isClose(error.tiltDegrees ?? .nan, -3))
        let flat = PlacementError.between(
            target: PlacementPose(center: Vec2(x: 1, z: 0), elevation: 1.3, tiltDegrees: 0),
            measured: PlacementPose(center: Vec2(x: 1, z: 0)))
        #expect(flat.rise == nil && flat.tiltDegrees == nil)
    }

    @Test func aPoseFromAnItemCarriesItsDesign() {
        let wallArt = PlacedItem(
            id: "art-1", kind: .wallArt, name: "Art", size: ItemSize(width: 1, depth: 0.05, height: 0.7),
            position: Vec2(x: 2, z: 0.03), yawDegrees: 0, elevation: 1.2, mount: .wall, placedBy: .user)
        let pose = PlacementPose(item: wallArt)
        #expect(pose == PlacementPose(center: Vec2(x: 2, z: 0.03), yawDegrees: 0, elevation: 1.2, tiltDegrees: 0))
        #expect(PlacementClass(item: wallArt) == .wall)

        let light = PlacedItem(
            id: "light-1", kind: .ceilingLight, name: "Light", size: ItemSize(width: 0.5, depth: 0.5, height: 0.3),
            position: Vec2(x: 2, z: 2), yawDegrees: 0, elevation: 2.1, mount: .wall, placedBy: .user)
        #expect(PlacementClass(item: light) == .ceiling)
        #expect(PlacementPose(item: light).tiltDegrees == nil)

        let lamp = PlacedItem(
            id: "lamp-1", kind: .tableLamp, name: "Lamp", size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
            position: Vec2(x: 1, z: 1), yawDegrees: 0, elevation: 0.6, mount: .surface, placedBy: .user)
        #expect(PlacementClass(item: lamp) == .surface)
    }

    @Test func aPoseIsFiniteOnlyWhenEveryPartIs() {
        #expect(PlacementPose(center: Vec2(x: 1, z: 1), yawDegrees: 3, elevation: 0, tiltDegrees: 0).isFinite)
        #expect(!PlacementPose(center: Vec2(x: .nan, z: 1)).isFinite)
        #expect(!PlacementPose(center: Vec2(x: 1, z: 1), yawDegrees: .infinity).isFinite)
        #expect(!PlacementPose(center: Vec2(x: 1, z: 1), elevation: .nan).isFinite)
    }

    @Test func aPosesBoxFallsBackToTheGivenYaw() {
        let size = ItemSize(width: 2, depth: 1, height: 0.8)
        let box = PlacementPose(center: Vec2(x: 1, z: 1)).box(size: size, fallbackYaw: 90)
        #expect(box == OrientedBox(center: Vec2(x: 1, z: 1), width: 2, depth: 1, yawDegrees: 90))
        let turned = PlacementPose(center: Vec2(x: 1, z: 1), yawDegrees: 30).box(size: size, fallbackYaw: 90)
        #expect(turned.yawDegrees == 30)
    }

    private func turn(target: Double, measured: Double, symmetry: YawSymmetry = .none) -> Double? {
        PlacementError.between(
            target: PlacementPose(center: Vec2(x: 0, z: 0), yawDegrees: target),
            measured: PlacementPose(center: Vec2(x: 0, z: 0), yawDegrees: measured),
            symmetry: symmetry
        ).turnDegrees
    }
}
