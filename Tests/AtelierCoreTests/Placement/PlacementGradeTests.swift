import AtelierCore
import Foundation
import Testing

/// Placement's tolerances, its grade and the far color's warmth (decisions 1291 and 1292).
struct PlacementGradeTests {
    @Test func constantsAreTheSpecsValues() {
        #expect(isClose(PlacementConstants.placedSlide, 0.0508, within: 1e-12))
        #expect(isClose(PlacementConstants.nearSlide, 0.1524, within: 1e-12))
        #expect(isClose(PlacementConstants.leaveSlide, 0.0762, within: 1e-12))
        #expect(isClose(PlacementConstants.placedRise, 0.0254, within: 1e-12))
        #expect(isClose(PlacementConstants.nearRise, 0.1016, within: 1e-12))
        #expect(isClose(PlacementConstants.leaveRise, 0.0381, within: 1e-12))
        #expect(PlacementConstants.placedTurnDegrees == 2)
        #expect(PlacementConstants.nearTurnDegrees == 10)
        #expect(PlacementConstants.leaveTurnDegrees == 3)
        #expect(PlacementConstants.placedTiltDegrees == 1)
        #expect(PlacementConstants.nearTiltDegrees == 5)
        #expect(PlacementConstants.leaveTiltDegrees == 1.5)
        #expect(isClose(PlacementConstants.maximumOffWall, 0.3048, within: 1e-12))
    }

    @Test func gradeIsTheWorstPart() {
        #expect(grade(.floor, slide: 0.03, turn: 1) == .placed)
        #expect(grade(.floor, slide: 0.03, turn: 5) == .near)
        #expect(grade(.floor, slide: 0.10, turn: 1) == .near)
        #expect(grade(.floor, slide: 0.20, turn: 0) == .far)
        #expect(grade(.floor, slide: 0.03, turn: 12) == .far)

        #expect(grade(.wall, slide: 0.03, rise: 0.02, tilt: 0.5) == .placed)
        #expect(grade(.wall, slide: 0.03, rise: 0.04, tilt: 0.5) == .near)
        #expect(grade(.wall, slide: 0.03, rise: 0.12, tilt: 0.5) == .far)
        #expect(grade(.wall, slide: 0.03, rise: 0.02, tilt: 2) == .near)
        #expect(grade(.wall, slide: 0.03, rise: 0.02, tilt: 6) == .far)
        #expect(grade(.wall, slide: 0.03, rise: 0.02, tilt: 6, gradesTilt: false) == .placed)
    }

    @Test func gradesOrderFarNearPlaced() {
        #expect(PlacementGrade.far < .near && PlacementGrade.near < .placed && PlacementGrade.far < .placed)
        #expect(!(PlacementGrade.placed < .near))
        #expect([PlacementGrade.placed, .far, .near].min() == .far)
    }

    @Test func placedHoldsUntilTheLeaveTolerance() {
        #expect(grade(.floor, slide: 0.07, previous: .placed) == .placed)
        #expect(grade(.floor, slide: 0.07, previous: .near) == .near)
        #expect(grade(.floor, slide: 0.08, previous: .placed) == .near)
        #expect(grade(.floor, slide: 0.03, turn: 2.5, previous: .placed) == .placed)
        #expect(grade(.floor, slide: 0.03, turn: 2.5, previous: .near) == .near)
        #expect(grade(.wall, slide: 0.03, rise: 0.03, previous: .placed) == .placed)
        #expect(grade(.wall, slide: 0.03, rise: 0.03, previous: .near) == .near)
        #expect(grade(.wall, slide: 0.03, tilt: 1.2, previous: .placed) == .placed)
    }

    @Test func aCeilingPieceGradesOnItsSlideAlone() {
        #expect(grade(.ceiling, slide: 0.03, turn: 90, rise: 1, tilt: 20) == .placed)
        #expect(grade(.ceiling, slide: 0.10, turn: 90, rise: 1, tilt: 20) == .near)
        #expect(grade(.ceiling, slide: 0.20) == .far)
        #expect(grade(.ceiling, slide: 0.07, previous: .placed) == .placed)
        #expect(grade(.ceiling, slide: 0.07, previous: .near) == .near)
    }

    @Test func aSurfacePieceGradesAsAFloorPiece() {
        #expect(grade(.surface, slide: 0.03, turn: 1) == .placed)
        #expect(grade(.surface, slide: 0.03, turn: 12) == .far)
    }

    @Test func warmthRisesFromColdToNear() {
        #expect(isClose(PlacementGrade.warmth(of: error(slide: 3.0), class: .floor), 0))
        #expect(isClose(PlacementGrade.warmth(of: error(slide: 0.1524), class: .floor), 1))
        #expect(isClose(PlacementGrade.warmth(of: error(slide: 1.5762), class: .floor), 0.5))
        #expect(isClose(PlacementGrade.warmth(of: error(slide: 5), class: .floor), 0))
        #expect(isClose(PlacementGrade.warmth(of: error(slide: 0.01), class: .floor), 1))
    }

    @Test func warmthIsTheLeastOfThePartsThatGrade() {
        func warmth(
            _ placementClass: PlacementClass, slide: Double = 0, turn: Double? = nil, rise: Double? = nil,
            tilt: Double? = nil, gradesTilt: Bool = true
        ) -> Double {
            PlacementGrade.warmth(
                of: error(slide: slide, turn: turn, rise: rise, tilt: tilt), class: placementClass,
                gradesTilt: gradesTilt)
        }
        #expect(warmth(.floor, turn: 90) == 0 && warmth(.floor, turn: -180) == 0 && warmth(.floor, turn: 10) == 1)
        #expect(isClose(warmth(.floor, turn: -50), 0.5) && isClose(warmth(.surface, turn: 50), 0.5))
        #expect(isClose(warmth(.floor, slide: 1.5762, turn: 30), 0.5))
        #expect(warmth(.wall, rise: -1) == 0 && isClose(warmth(.wall, rise: 0.5508), 0.5))
        #expect(warmth(.wall, tilt: 45) == 0 && isClose(warmth(.wall, tilt: -25), 0.5))
        // Parts that do not grade do not count.
        #expect(warmth(.wall, tilt: 45, gradesTilt: false) == 1)
        #expect(warmth(.floor, rise: 1, tilt: 45) == 1 && warmth(.ceiling, turn: 90, rise: 1, tilt: 45) == 1)
        #expect(warmth(.floor, turn: .nan) == 0 && warmth(.wall, rise: .infinity) == 0)
    }

    @Test func nonFiniteReadingsGradeFar() {
        let nanSlide = PlacementError(slide: Vec2(x: .nan, z: 0), turnDegrees: 0)
        #expect(PlacementGrade.of(nanSlide, class: .floor) == .far)
        #expect(PlacementGrade.of(nanSlide, class: .ceiling) == .far)
        #expect(PlacementGrade.warmth(of: nanSlide, class: .floor) == 0)
        #expect(grade(.floor, slide: 0.01, turn: .nan) == .far)
        #expect(grade(.wall, slide: 0.01, rise: .infinity) == .far)
    }

    private func error(slide: Double, turn: Double? = nil, rise: Double? = nil, tilt: Double? = nil) -> PlacementError {
        PlacementError(slide: Vec2(x: slide, z: 0), turnDegrees: turn, rise: rise, tiltDegrees: tilt)
    }

    private func grade(
        _ placementClass: PlacementClass, slide: Double, turn: Double? = nil, rise: Double? = nil, tilt: Double? = nil,
        previous: PlacementGrade? = nil, gradesTilt: Bool = true
    ) -> PlacementGrade {
        PlacementGrade.of(
            error(slide: slide, turn: turn, rise: rise, tilt: tilt), class: placementClass, previous: previous,
            gradesTilt: gradesTilt)
    }
}
