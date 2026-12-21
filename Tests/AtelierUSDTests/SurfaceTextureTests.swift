import AtelierCore
import Testing

@testable import AtelierUSD

/// Where a point of a surface samples its image, turned in quarter turns (decision 824), stretched or tiled at a real
/// size (decision 1185).
struct SurfaceTextureTests {
    static let corners: [(Double, Double)] = [(0, 0), (1, 0), (1, 1), (0, 1), (0.25, 0.75)]

    @Test func noTurnIsTheIdentity() {
        for (u, v) in Self.corners {
            let st = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 0)
            #expect(st.s == u && st.t == v)
        }
    }

    @Test func oneTurnPutsTheLeftEdgeAlongTheTop() {
        let topLeft = SurfaceTexture.coordinate(u: 0, v: 1, quarterTurns: 1)
        #expect(topLeft.s == 0 && topLeft.t == 0)
        let topRight = SurfaceTexture.coordinate(u: 1, v: 1, quarterTurns: 1)
        #expect(topRight.s == 0 && topRight.t == 1)
        let point = SurfaceTexture.coordinate(u: 0.25, v: 0.75, quarterTurns: 1)
        #expect(point.s == 0.25 && point.t == 0.25)
    }

    @Test func fourTurnsAreNone() {
        for (u, v) in Self.corners {
            let four = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 4)
            let none = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 0)
            #expect(four.s == none.s && four.t == none.t)
            let two = SurfaceTexture.coordinate(u: u, v: v, quarterTurns: 2)
            #expect(two.s == 1 - u && two.t == 1 - v)
        }
    }

    // MARK: Tiled walls and the floor (decision 1185)

    static let tile = madeUpTile(width: 0.5, height: 0.7)

    @Test func aTiledWallRepeatsInMetersFromTheCeiling() {
        let top = SurfaceTexture.tiledWall(
            along: 0, y: 2.4, before: 0, ceilingHeight: 2.4, tile: Self.tile, quarterTurns: 0)
        #expect(top.s == 0 && top.t == 0)
        let point = SurfaceTexture.tiledWall(
            along: 1.0, y: 1.7, before: 0, ceilingHeight: 2.4, tile: Self.tile, quarterTurns: 0)
        #expect(abs(point.s - -2) < 1e-12 && abs(point.t - -1) < 1e-12)
        // `before` carries on from the walls before.
        let carried = SurfaceTexture.tiledWall(
            along: 0, y: 2.4, before: 1.0, ceilingHeight: 2.4, tile: Self.tile, quarterTurns: 0)
        #expect(abs(carried.s - -2) < 1e-12)
    }

    @Test func aTurnSwapsWhichTileSideDividesWhichAxis() {
        // One turn gives `(1 - v, u)`: `u`, divided by the tile's height, is `t`.
        let turned = SurfaceTexture.tiledWall(
            along: 0.7, y: 2.4, before: 0, ceilingHeight: 2.4, tile: Self.tile, quarterTurns: 1)
        #expect(abs(turned.t - -1) < 1e-12)
        #expect(abs(turned.s - 1) < 1e-12)
        // And `v`, divided by its width.
        let lower = SurfaceTexture.tiledWall(
            along: 0, y: 1.9, before: 0, ceilingHeight: 2.4, tile: Self.tile, quarterTurns: 1)
        #expect(abs(lower.s - 2) < 1e-12)
    }

    @Test func anUntiledFloorStretchesOverItsBox() {
        let bounds = (min: Vec2(x: -1, z: 0.5), max: Vec2(x: 3, z: 2.5))
        let corner = SurfaceTexture.stretchedFloor(Vec2(x: -1, z: 2.5), bounds: bounds, quarterTurns: 0)
        #expect(corner.s == 0 && corner.t == 0)
        let opposite = SurfaceTexture.stretchedFloor(Vec2(x: 3, z: 0.5), bounds: bounds, quarterTurns: 0)
        #expect(opposite.s == 1 && opposite.t == 1)
        let turned = SurfaceTexture.stretchedFloor(Vec2(x: 0, z: 2), bounds: bounds, quarterTurns: 1)
        let expected = SurfaceTexture.coordinate(u: 0.25, v: 0.25, quarterTurns: 1)
        #expect(turned.s == expected.s && turned.t == expected.t)
    }

    @Test func aTiledFloorAtZeroRunsAlongX() {
        let tile = madeUpTile(width: 0.2, height: 1.2)
        let origin = SurfaceTexture.tiledFloor(Vec2(x: 1, z: 1), tile: tile, directionDegrees: 0)
        let along = SurfaceTexture.tiledFloor(Vec2(x: 1.2, z: 1), tile: tile, directionDegrees: 0)
        #expect(abs(along.s - origin.s - 1) < 1e-9)
        #expect(abs(along.t - origin.t) < 1e-9)
        let across = SurfaceTexture.tiledFloor(Vec2(x: 1, z: 2.2), tile: tile, directionDegrees: 0)
        #expect(abs(across.s - origin.s) < 1e-9)
        #expect(abs(abs(across.t - origin.t) - 1) < 1e-9)
    }

    @Test func aTiledFloorAtNinetyRunsAlongZ() {
        let tile = madeUpTile(width: 0.2, height: 1.2)
        let origin = SurfaceTexture.tiledFloor(Vec2(x: 1, z: 1), tile: tile, directionDegrees: 90)
        let along = SurfaceTexture.tiledFloor(Vec2(x: 1, z: 1.2), tile: tile, directionDegrees: 90)
        #expect(abs(abs(along.s - origin.s) - 1) < 1e-9)
        #expect(abs(along.t - origin.t) < 1e-9)
        let across = SurfaceTexture.tiledFloor(Vec2(x: 2.2, z: 1), tile: tile, directionDegrees: 90)
        #expect(abs(across.s - origin.s) < 1e-9)
        #expect(abs(abs(across.t - origin.t) - 1) < 1e-9)
    }
}
