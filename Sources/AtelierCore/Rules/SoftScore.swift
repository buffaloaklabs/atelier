import Foundation

/// How soft rules turn a measurement into a score (spec section 6).
public enum SoftScore {
    /// 1 inside `ideal`, falling linearly to 0 at the edge of `acceptable`, and 0 outside `acceptable`.
    ///
    /// A one-sided range uses `.infinity` for its open end, such as `0.91...Double.infinity`. When an ideal bound
    /// coincides with the acceptable bound, the score steps from 1 to 0 there. `ideal` should lie within `acceptable`.
    public static func score(_ value: Double, ideal: ClosedRange<Double>, acceptable: ClosedRange<Double>) -> Double {
        guard !value.isNaN else { return 0 }
        if ideal.contains(value) { return 1 }
        guard acceptable.contains(value) else { return 0 }
        if value < ideal.lowerBound {
            let span = ideal.lowerBound - acceptable.lowerBound
            return span > 0 ? max(0, 1 - (ideal.lowerBound - value) / span) : 0
        }
        let span = acceptable.upperBound - ideal.upperBound
        return span > 0 ? max(0, 1 - (value - ideal.upperBound) / span) : 0
    }
}

extension DesignRule {
    /// A soft finding scored by its measurements: the lowest `SoftScore` among those with both ranges. It passes while
    /// that score is above zero, that is while every measurement is inside its acceptable range.
    func scored(
        _ message: String,
        itemIDs: [String] = [],
        openingIDs: [String] = [],
        featureIDs: [String] = [],
        measurements: [RuleMeasurement],
        overlays: [Overlay] = []
    ) -> RuleFinding {
        let score =
            measurements.compactMap { measurement -> Double? in
                guard let ideal = measurement.ideal, let acceptable = measurement.acceptable else { return nil }
                return SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable)
            }.min() ?? 1
        return finding(
            score > 0 ? .pass : .fail, message, itemIDs: itemIDs, openingIDs: openingIDs, featureIDs: featureIDs,
            measurements: measurements, score: score, overlays: overlays)
    }

    /// A pass-or-fail soft finding: score 1 when it passes, 0 when it fails.
    func judged(
        _ passed: Bool,
        _ message: String,
        itemIDs: [String] = [],
        openingIDs: [String] = [],
        featureIDs: [String] = [],
        measurements: [RuleMeasurement] = [],
        overlays: [Overlay] = []
    ) -> RuleFinding {
        finding(
            passed ? .pass : .fail, message, itemIDs: itemIDs, openingIDs: openingIDs, featureIDs: featureIDs,
            measurements: measurements, score: passed ? 1 : 0, overlays: overlays)
    }
}

extension RuleMeasurement {
    /// The measurement for a person: the value, and the ideal range when there is one, in feet and inches for
    /// lengths, such as "1′ 5″ (ideal 1′ 4″ to 1′ 6″)".
    var described: String {
        let text = format(value)
        guard let ideal else { return text }
        return "\(text) (ideal \(describe(ideal)))"
    }

    private func format(_ number: Double) -> String {
        switch unit {
        case .meters: feetAndInches(number)
        case .degrees: String(format: "%.0f°", number)
        case .ratio: String(format: "%.2f", number)
        }
    }

    private func describe(_ range: ClosedRange<Double>) -> String {
        switch (range.lowerBound.isFinite && range.lowerBound > 0, range.upperBound.isFinite) {
        case (true, true): "\(format(range.lowerBound)) to \(format(range.upperBound))"
        case (true, false): "at least \(format(range.lowerBound))"
        case (false, true): "at most \(format(range.upperBound))"
        case (false, false): "any"
        }
    }
}
