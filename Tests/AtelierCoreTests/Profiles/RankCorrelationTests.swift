import Foundation
import Testing

@testable import AtelierCore

/// Spearman's rank correlation and its bootstrap interval (decision 1249).
struct RankCorrelationTests {
    @Test func ranksAverageTies() {
        #expect(RankCorrelation.ranks([1, 2, 2, 3]) == [1, 2.5, 2.5, 4])
        // The ranks are in the values' own places, and a tie of three shares the middle one.
        #expect(RankCorrelation.ranks([9, 5, 9, 1, 9]) == [4, 2, 4, 1, 4])
        #expect(RankCorrelation.ranks([]).isEmpty)
    }

    @Test func spearmanKnownValues() throws {
        #expect(RankCorrelation.spearman([1, 2, 3, 4], [10, 20, 30, 40]) == 1)
        #expect(RankCorrelation.spearman([1, 2, 3, 4], [40, 30, 20, 10]) == -1)
        // The order alone counts, not the distances.
        #expect(RankCorrelation.spearman([1, 2, 3, 4], [1, 10, 100, 1000]) == 1)
        let tied = try #require(RankCorrelation.spearman([1, 2, 2, 3], [1, 3, 2, 4]))
        #expect(abs(tied - 3 / 10.0.squareRoot()) < 1e-12)
        #expect(RankCorrelation.spearman([1, 2], [1, 2]) == nil)
        #expect(RankCorrelation.spearman([1, 1, 1], [1, 2, 3]) == nil)
        #expect(RankCorrelation.spearman([1, 2, 3], [4, 4, 4]) == nil)
        #expect(RankCorrelation.spearman([1, 2, 3], [1, 2, 3, 4]) == nil)
    }

    @Test func bootstrapIsSeededAndBrackets() throws {
        var generator = SeededGenerator(seed: 7)
        let x = (0..<30).map(Double.init)
        let y = x.map { $0 + 20 * generator.unit() }
        let rho = try #require(RankCorrelation.spearman(x, y))
        let interval = try #require(RankCorrelation.bootstrap(x, y))
        #expect(interval == RankCorrelation.bootstrap(x, y))
        #expect(interval != RankCorrelation.bootstrap(x, y, seed: 2))
        #expect(interval.lower < rho && rho < interval.upper)
        let narrower = try #require(RankCorrelation.bootstrap(x, y, level: 0.5))
        #expect(interval.lower < narrower.lower && narrower.upper < interval.upper)
    }

    /// Of three pairs many draws repeat one of them alone and have no correlation, and the others still give an interval.
    @Test func aDrawWithNoCorrelationIsLeftOut() {
        #expect(RankCorrelation.bootstrap([1, 2, 3], [1, 2, 3]) == RankCorrelation.Interval(lower: 1, upper: 1))
        #expect(RankCorrelation.bootstrap([1, 1, 1], [1, 2, 3]) == nil)
        #expect(RankCorrelation.bootstrap([1, 2, 3], [1, 2, 3], resamples: 0) == nil)
    }
}
