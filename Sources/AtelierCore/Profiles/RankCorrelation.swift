import Foundation

/// Spearman's rank correlation, and a bootstrap interval for it (decision 1249). It says how far two lists put the same
/// things in one order, whatever the distances between their values.
public enum RankCorrelation {
    /// The least number of pairs a correlation is given for: 3, since two always agree or disagree wholly.
    /// Interpretation.
    public static let minimumPairs = 3

    public struct Interval: Codable, Sendable, Equatable {
        public var lower: Double
        public var upper: Double

        public init(lower: Double, upper: Double) {
            self.lower = lower
            self.upper = upper
        }
    }

    /// Each value's rank from 1 for the least, equal values sharing the mean of the ranks they take up.
    public static func ranks(_ values: [Double]) -> [Double] {
        let order = values.indices.sorted { values[$0] < values[$1] }
        var ranks = Array(repeating: 0.0, count: values.count)
        var start = 0
        while start < order.count {
            var end = start
            while end + 1 < order.count, values[order[end + 1]] == values[order[start]] { end += 1 }
            for position in start...end { ranks[order[position]] = Double(start + end) / 2 + 1 }
            start = end + 1
        }
        return ranks
    }

    /// The correlation of the two lists' ranks, from −1 to 1; `nil` with fewer than `minimumPairs` pairs, with lists of
    /// different lengths, or when every value of one side is the same.
    public static func spearman(_ x: [Double], _ y: [Double]) -> Double? {
        guard x.count == y.count, x.count >= minimumPairs else { return nil }
        // Any list of n ranks has this mean, ties or not.
        let mean = Double(x.count + 1) / 2
        var products = 0.0
        var squaresX = 0.0
        var squaresY = 0.0
        for (rankX, rankY) in zip(ranks(x), ranks(y)) {
            products += (rankX - mean) * (rankY - mean)
            squaresX += (rankX - mean) * (rankX - mean)
            squaresY += (rankY - mean) * (rankY - mean)
        }
        guard squaresX > 0, squaresY > 0 else { return nil }
        return min(max(products / (squaresX * squaresY).squareRoot(), -1), 1)
    }

    /// The percentile bootstrap interval of `spearman(_:_:)`: `resamples` draws of as many pairs, with replacement, and
    /// the middle `level` of their correlations. A draw without a correlation, all of whose stars may be the same, is
    /// left out. `nil` when the pairs have no correlation or no draw has one. The same seed gives the same interval.
    public static func bootstrap(
        _ x: [Double], _ y: [Double], resamples: Int = 2_000, seed: UInt64 = 1, level: Double = 0.95
    ) -> Interval? {
        guard spearman(x, y) != nil else { return nil }
        var generator = SeededGenerator(seed: seed)
        var correlations: [Double] = []
        for _ in 0..<resamples {
            let drawn = x.indices.map { _ in Int(generator.unit() * Double(x.count)) }
            if let correlation = spearman(drawn.map { x[$0] }, drawn.map { y[$0] }) { correlations.append(correlation) }
        }
        guard !correlations.isEmpty else { return nil }
        correlations.sort()
        return Interval(
            lower: TasteFit.percentile(correlations, (1 - level) / 2),
            upper: TasteFit.percentile(correlations, (1 + level) / 2))
    }
}
