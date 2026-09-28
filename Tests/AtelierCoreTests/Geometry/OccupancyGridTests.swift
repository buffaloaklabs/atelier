import Testing

@testable import AtelierCore

struct OccupancyGridTests {
    /// A 4 × 4 room split across the middle by a 0.1 m wall of blocked cells with a 0.70 m gap at x 1.65…2.35.
    private func splitRoom() -> OccupancyGrid {
        var grid = OccupancyGrid(outline: rectangle(width: 4, depth: 4))
        grid.block(OrientedBox(center: Vec2(x: 0.825, z: 2), width: 1.65, depth: 0.1, yawDegrees: 0).shape)
        grid.block(OrientedBox(center: Vec2(x: 3.175, z: 2), width: 1.65, depth: 0.1, yawDegrees: 0).shape)
        return grid
    }

    private let above = Vec2(x: 2, z: 1)
    private let below = Vec2(x: 2, z: 3)

    @Test func gapConnectsAt61CentimetersButNot91() {
        let grid = splitRoom()
        #expect(grid.eroded(by: 0.61 / 2).reachable(from: above).contains(below))
        #expect(!grid.eroded(by: 0.91 / 2).reachable(from: above).contains(below))
        #expect(grid.widestPath(from: above, to: below, candidates: [0.61, 0.76, 0.91]) == 0.61)
    }

    @Test func noCandidateFitsANarrowGap() {
        let grid = splitRoom()
        #expect(grid.widestPath(from: above, to: below, candidates: [0.76, 0.91]) == nil)
    }

    @Test func blockedCellsAreNotFree() {
        let grid = splitRoom()
        #expect(!grid.isFree(Vec2(x: 1, z: 2)))
        #expect(grid.isFree(Vec2(x: 2, z: 2)))
        #expect(!grid.isFree(Vec2(x: 5, z: 2)))
    }

    @Test func cellsOutsideTheOutlineAreBlocked() {
        let grid = OccupancyGrid(outline: lShapedOutline)
        #expect(!grid.isFree(Vec2(x: 5, z: 1)))
        #expect(grid.isFree(Vec2(x: 5, z: 3)))
    }

    @Test func fullyEnclosedPocketIsUnreachable() {
        var grid = OccupancyGrid(outline: rectangle(width: 4, depth: 4))
        // A closed square ring of walls around (3, 3).
        grid.block(OrientedBox(center: Vec2(x: 3, z: 2.5), width: 1.1, depth: 0.1, yawDegrees: 0).shape)
        grid.block(OrientedBox(center: Vec2(x: 3, z: 3.5), width: 1.1, depth: 0.1, yawDegrees: 0).shape)
        grid.block(OrientedBox(center: Vec2(x: 2.5, z: 3), width: 1.1, depth: 0.1, yawDegrees: 90).shape)
        grid.block(OrientedBox(center: Vec2(x: 3.5, z: 3), width: 1.1, depth: 0.1, yawDegrees: 90).shape)
        let reachable = grid.reachable(from: Vec2(x: 0.5, z: 0.5))
        #expect(!reachable.contains(Vec2(x: 3, z: 3)))
        #expect(reachable.contains(Vec2(x: 3.8, z: 0.5)))
    }

    @Test func largestEmptyDiscInAnEmptyRoomTouchesTheShortWalls() {
        let grid = OccupancyGrid(outline: rectangle(width: 4, depth: 3))
        let disc = grid.largestEmptyDisc()
        #expect(isClose(disc.radius, 1.5, within: 0.05))
        #expect(isClose(disc.center.z, 1.5, within: 0.05))
    }

    @Test func floodFillDoesNotJumpABarrierOneCellThick() {
        // A 2 × 2 room cut by a diagonal barrier of single cells, one per row: the cells with column + row == 39.
        var grid = OccupancyGrid(outline: rectangle(width: 2, depth: 2))
        for column in 0..<40 {
            let center = grid.center(column: column, row: 39 - column)
            grid.block(OrientedBox(center: center, width: 0.01, depth: 0.01, yawDegrees: 0).shape)
        }
        let nearSide = grid.center(column: 10, row: 28)
        let farSide = grid.center(column: 20, row: 25)
        #expect(grid.isFree(nearSide) && grid.isFree(farSide))
        #expect(!grid.reachable(from: nearSide).contains(farSide))
        #expect(!grid.reachable(from: farSide).contains(nearSide))
    }

    @Test func pointOnABlockedCellSeedsFromItsFreeNeighbors() {
        var grid = OccupancyGrid(outline: rectangle(width: 2, depth: 2))
        grid.block(OrientedBox(center: Vec2(x: 1.025, z: 1.025), width: 0.01, depth: 0.01, yawDegrees: 0).shape)
        #expect(!grid.isFree(Vec2(x: 1.025, z: 1.025)))
        #expect(grid.reachable(from: Vec2(x: 1.025, z: 1.025)).contains(Vec2(x: 0.2, z: 0.2)))
    }

    @Test func obstacleThinnerThanACellStillDisconnectsTheRoom() {
        // 3 cm wide, between the cell centers at x 2.025 and 2.075, running the full depth of the room.
        var grid = OccupancyGrid(outline: rectangle(width: 4, depth: 4))
        grid.block(OrientedBox(center: Vec2(x: 2.045, z: 2), width: 0.03, depth: 4, yawDegrees: 0).shape)
        #expect(!grid.reachable(from: Vec2(x: 1, z: 2)).contains(Vec2(x: 3, z: 2)))
    }

    @Test func obstacleBlocksOnlyTheCellsItOverlaps() {
        // Exactly one cell wide and aligned to the cell edges: its neighbors stay free.
        var grid = OccupancyGrid(outline: rectangle(width: 4, depth: 4))
        grid.block(OrientedBox(center: Vec2(x: 2.025, z: 2), width: 0.05, depth: 1, yawDegrees: 0).shape)
        #expect(!grid.isFree(Vec2(x: 2.025, z: 2)))
        #expect(grid.isFree(Vec2(x: 1.975, z: 2)))
        #expect(grid.isFree(Vec2(x: 2.075, z: 2)))
    }

    @Test func nonPositiveCellSizeStops() async {
        await #expect(processExitsWith: .failure) {
            _ = OccupancyGrid(outline: rectangle(width: 4, depth: 4), cellSize: 0)
        }
    }

    @Test func erosionKeepsCellsFarFromWalls() {
        let eroded = OccupancyGrid(outline: rectangle(width: 4, depth: 3)).eroded(by: 0.3)
        #expect(eroded.isFree(Vec2(x: 2, z: 1.5)))
        #expect(eroded.isFree(Vec2(x: 0.32, z: 1.5)))
        #expect(!eroded.isFree(Vec2(x: 0.27, z: 1.5)))
    }
}
