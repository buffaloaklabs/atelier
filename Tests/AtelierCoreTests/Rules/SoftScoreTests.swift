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

    // MARK: Two tiers (decision 272)

    /// A knee below the ideal: 1 at the ideal's bound, the knee's score at the knee, 0 at the acceptable limit, and
    /// linear in two pieces between.
    @Test func aKneeMakesTwoTiersBelowTheIdeal() {
        let knee = SoftScore.Knee(value: 0.61, score: 0.8)
        func score(_ value: Double) -> Double {
            SoftScore.score(value, ideal: 0.76...Double.infinity, acceptable: 0.46...Double.infinity, knee: knee)
        }
        #expect(score(0.76) == 1 && score(3) == 1)
        #expect(isClose(score(0.61), 0.8))
        #expect(score(0.46) == 0 && score(0.30) == 0)
        #expect(isClose(score(0.685), 0.9))
        #expect(isClose(score(0.535), 0.4))
    }

    /// A knee above an "at most" ideal works the same way upward.
    @Test func aKneeMakesTwoTiersAboveTheIdeal() {
        let knee = SoftScore.Knee(value: 0.20, score: 0.8)
        func score(_ value: Double) -> Double {
            SoftScore.score(value, ideal: 0...0.10, acceptable: 0...0.30, knee: knee)
        }
        #expect(score(0.05) == 1 && score(0.10) == 1)
        #expect(isClose(score(0.15), 0.9))
        #expect(isClose(score(0.20), 0.8))
        #expect(isClose(score(0.25), 0.4))
        #expect(score(0.30) == 0 && score(0.5) == 0)
    }

    /// The two pieces meet: 1 mm steps across the whole ramp never change the score by more than the steeper piece's
    /// slope allows.
    @Test func theTwoTiersHaveNoStep() {
        let knee = SoftScore.Knee(value: 0.61, score: 0.8)
        var previous = 0.0
        for millimeter in 400...800 {
            let value = Double(millimeter) / 1000
            let score = SoftScore.score(
                value, ideal: 0.76...Double.infinity, acceptable: 0.46...Double.infinity, knee: knee)
            #expect(abs(score - previous) <= 0.8 / 150 + 1e-9, "\(value)")
            previous = score
        }
    }

    /// No knee leaves today's linear ramp exactly, and a knee on one side leaves the other side's ramp alone.
    @Test func noKneeLeavesTheRamp() {
        let above = SoftScore.Knee(value: 0.5, score: 0.8)
        for value in stride(from: 0.3, through: 1.0, by: 0.01) {
            let ideal = 0.91...Double.infinity
            let acceptable = 0.61...Double.infinity
            let plain = SoftScore.score(value, ideal: ideal, acceptable: acceptable)
            #expect(SoftScore.score(value, ideal: ideal, acceptable: acceptable, knee: nil) == plain)
            if value < 0.46 {
                #expect(
                    SoftScore.score(value, ideal: 0.41...0.46, acceptable: 0.35...0.55, knee: above)
                        == SoftScore.score(value, ideal: 0.41...0.46, acceptable: 0.35...0.55))
            }
        }
    }
}
