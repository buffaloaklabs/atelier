import Testing

@testable import AtelierCore

struct SoftScoreTests {
    @Test func insideTheIdealRangeScoresOne() {
        #expect(SoftScore.score(0.43, ideal: 0.41...0.46, acceptable: 0.35...0.55) == 1)
    }

    @Test func halfwayToTheAcceptableBoundScoresOneHalf() {
        #expect(isClose(SoftScore.score(0.38, ideal: 0.41...0.46, acceptable: 0.35...0.55), 0.5))
        #expect(isClose(SoftScore.score(0.505, ideal: 0.41...0.46, acceptable: 0.35...0.55), 0.5))
    }

    @Test func outsideTheAcceptableRangeScoresZero() {
        #expect(SoftScore.score(0.30, ideal: 0.41...0.46, acceptable: 0.35...0.55) == 0)
        #expect(SoftScore.score(0.35, ideal: 0.41...0.46, acceptable: 0.35...0.55) == 0)
        #expect(SoftScore.score(0.60, ideal: 0.41...0.46, acceptable: 0.35...0.55) == 0)
    }

    @Test func oneSidedRangesUseInfinity() {
        let ideal = 0.91...Double.infinity
        let acceptable = 0.61...Double.infinity
        #expect(isClose(SoftScore.score(0.76, ideal: ideal, acceptable: acceptable), 0.5))
        #expect(SoftScore.score(3, ideal: ideal, acceptable: acceptable) == 1)
        #expect(SoftScore.score(0.5, ideal: ideal, acceptable: acceptable) == 0)
    }

    @Test func coincidingBoundsMakeAStep() {
        #expect(SoftScore.score(0.15, ideal: 0...0.15, acceptable: 0...0.15) == 1)
        #expect(SoftScore.score(0.16, ideal: 0...0.15, acceptable: 0...0.15) == 0)
    }

    @Test func notANumberScoresZero() {
        #expect(SoftScore.score(.nan, ideal: 0...1, acceptable: 0...2) == 0)
    }
}
