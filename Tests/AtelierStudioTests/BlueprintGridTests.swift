import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The blueprint grid's tile, phase and thinning (decision 411).
struct BlueprintGridTests {
    @Test func theTileIsFourFeet() {
        let grid = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 100)
        #expect(abs(grid.tileSize - 121.92) < 1e-9)
    }

    @Test func thePhaseAnchorsTheTileToTheRoomsOrigin() {
        let near = BlueprintGrid(origin: PlanScene.Point(x: 13, y: 7), pointsPerMeter: 100)
        #expect(abs(near.phase.x - 13) < 1e-9 && abs(near.phase.y - 7) < 1e-9)
        let far = BlueprintGrid(origin: PlanScene.Point(x: 200, y: -50), pointsPerMeter: 100)
        #expect(abs(far.phase.x - (200 - 121.92)) < 1e-9)
        #expect(abs(far.phase.y - (121.92 - 50)) < 1e-9)
    }

    @Test func theTileHoldsSixteenDotsAFootApart() {
        let grid = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 100)
        #expect(grid.marks == .dotsAndPluses)
        #expect(grid.dotCenters.count == 16)
        let expected = [0, 30.48, 60.96, 91.44]
        let xs = Set(grid.dotCenters.map { ($0.x * 100).rounded() / 100 })
        let ys = Set(grid.dotCenters.map { ($0.y * 100).rounded() / 100 })
        #expect(xs == Set(expected))
        #expect(ys == Set(expected))
        #expect(grid.plusCenter == PlanScene.Point(x: 0, y: 0))
    }

    @Test func dotsThinOutUnderTwelvePoints() {
        let grid = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 39)
        #expect(grid.marks == .plusesOnly)
        #expect(grid.dotCenters.isEmpty)
    }

    @Test func nothingIsDrawnWhenFourFeetIsUnderTwentyFourPoints() {
        let grid = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 19)
        #expect(grid.marks == .none)
    }

    @Test func theTileKeyChangesWithTheScaleNotThePan() {
        let first = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 80)
        let panned = BlueprintGrid(origin: PlanScene.Point(x: 57, y: -12), pointsPerMeter: 80)
        let zoomed = BlueprintGrid(origin: PlanScene.Point(x: 0, y: 0), pointsPerMeter: 90)
        #expect(first.tileKey == panned.tileKey)
        #expect(first.tileKey != zoomed.tileKey)
    }
}
