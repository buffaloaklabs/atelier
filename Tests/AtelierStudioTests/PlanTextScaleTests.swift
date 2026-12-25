import AtelierCore
import Testing

@testable import AtelierStudio

/// The text scale a plan pane builds its scenes with (decision 420).
struct PlanTextScaleTests {
    @Test(arguments: [0.6, 1, 2.2, 3])
    func theLargestLabelComesToTheTarget(_ viewportScale: Double) throws {
        let textScale = try #require(PlanTextScale.textScale(viewportScale: viewportScale))
        let largest = try #require(PlanOptions.labelSizes(for: .blueprint).first)
        #expect(abs(largest * textScale * viewportScale - PlanTextScale.targetPoints) < 1e-9)
    }

    @Test func aPaneWithNoScaleHasNothingToChoose() {
        #expect(PlanTextScale.textScale(viewportScale: 0) == nil)
        #expect(PlanTextScale.textScale(viewportScale: .infinity) == nil)
        #expect(PlanTextScale.candidates(viewportScale: 0).isEmpty)
        #expect(!PlanTextScale().needsChoosing(viewportScale: 0))
    }

    @Test func theTextScaleStaysInItsRange() {
        #expect(PlanTextScale.textScale(viewportScale: 100) == PlanTextScale.range.lowerBound)
        #expect(PlanTextScale.textScale(viewportScale: 0.01) == PlanTextScale.range.upperBound)
    }

    @Test func theCandidatesRunFromTheTargetToTheFloor() throws {
        let candidates = PlanTextScale.candidates(viewportScale: 1)
        let largest = try #require(PlanOptions.labelSizes(for: .blueprint).first)
        #expect(abs(try #require(candidates.first) * largest - PlanTextScale.targetPoints) < 1e-9)
        #expect(abs(try #require(candidates.last) * largest - PlanTextScale.floorPoints) < 1e-9)
        // No two neighbors within `nearFloor` of each other: none builds nearly the plan of the next.
        #expect(zip(candidates, candidates.dropFirst()).allSatisfy { $0 > $1 * (1 + PlanTextScale.nearFloor) })
    }

    @Test func aLargerTextSizeStartsHigherAndEndsAtTheSameFloor() throws {
        let plain = PlanTextScale.candidates(viewportScale: 1)
        let large = PlanTextScale.candidates(viewportScale: 1, target: 2 * PlanTextScale.targetPoints)
        #expect(abs(try #require(large.first) - 2 * (try #require(plain.first))) < 1e-9)
        #expect(large.last == plain.last)
    }

    @Test func aStoppedChoiceChoosesNothing() {
        var tried = 0
        let chosen = PlanTextScale.choose(
            from: [2.0, 1.8, 1.6],
            shouldStop: { tried == 1 },
            unplaced: { _ in
                tried += 1
                return 1
            })
        #expect(chosen == nil)
        #expect(tried == 1)
    }

    @Test func theLargestScaleWithTheFewestUnplacedLabelsIsChosen() {
        let candidates = [2.0, 1.8, 1.6, 1.4]
        // None clean: the largest of those leaving the fewest.
        #expect(PlanTextScale.choose(from: candidates) { $0 > 1.7 ? 3 : 1 } == 1.6)
        // The first clean one, without trying the rest.
        var tried: [Double] = []
        let chosen = PlanTextScale.choose(from: candidates) { scale in
            tried.append(scale)
            return scale > 1.7 ? 2 : 0
        }
        #expect(chosen == 1.6)
        #expect(tried == [2.0, 1.8, 1.6])
        #expect(PlanTextScale.choose(from: []) { _ in 0 } == nil)
    }

    @Test func aSmallChangeKeepsTheChoice() {
        var scale = PlanTextScale()
        #expect(scale.needsChoosing(viewportScale: 2))
        scale.adopt(0.5, fittedScale: 2)
        #expect(scale.current == 0.5)
        // Within 10% of the fitted scale chosen for: no new choice.
        #expect(!scale.needsChoosing(viewportScale: 2.15))
        #expect(!scale.needsChoosing(viewportScale: 1.85))
        #expect(scale.needsChoosing(viewportScale: 2.4))
        #expect(scale.needsChoosing(viewportScale: 1.6))
    }
}
