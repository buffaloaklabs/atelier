import Foundation

/// How soft rules turn a measurement into a score (spec section 6).
public enum SoftScore {
    /// A value between an ideal range and the edge of its acceptable range, and the score it takes there: the middle
    /// point of a two-tier threshold (decision 272). On the knee's side of the ideal the score falls linearly from 1 at
    /// the ideal's bound to `score` at `value`, then linearly from `score` to 0 at the acceptable bound, so it has no
    /// step. Encodes as `{"score": 0.8, "value": 0.61}`.
    public struct Knee: Codable, Sendable, Equatable {
        public var value: Double
        public var score: Double

        public init(value: Double, score: Double) {
            self.value = value
            self.score = score
        }
    }

    /// 1 inside `ideal`, falling linearly to 0 at the edge of `acceptable`, and 0 outside `acceptable`.
    ///
    /// A one-sided range uses `.infinity` for its open end, such as `0.91...Double.infinity`. When an ideal bound
    /// coincides with the acceptable bound, the score steps from 1 to 0 there. `ideal` should lie within `acceptable`.
    ///
    /// With a `knee` the fall on the knee's side is two linear pieces instead of one: 1 at the ideal's bound,
    /// `knee.score` at `knee.value`, 0 at the acceptable bound. The knee is on the low side when its value lies below
    /// the ideal and on the high side when it lies above; the other side keeps the single ramp. A knee outside the
    /// acceptable range, or inside the ideal one, is ignored. With no knee the score is exactly what it was before
    /// knees existed.
    public static func score(
        _ value: Double, ideal: ClosedRange<Double>, acceptable: ClosedRange<Double>, knee: Knee? = nil
    ) -> Double {
        guard !value.isNaN else { return 0 }
        if ideal.contains(value) { return 1 }
        guard acceptable.contains(value) else { return 0 }
        if value < ideal.lowerBound {
            if let knee, knee.value < ideal.lowerBound, knee.value > acceptable.lowerBound {
                return twoPieces(
                    distance: ideal.lowerBound - value, kneeDistance: ideal.lowerBound - knee.value,
                    limitDistance: ideal.lowerBound - acceptable.lowerBound, kneeScore: knee.score)
            }
            let span = ideal.lowerBound - acceptable.lowerBound
            return span > 0 ? max(0, 1 - (ideal.lowerBound - value) / span) : 0
        }
        if let knee, knee.value > ideal.upperBound, knee.value < acceptable.upperBound {
            return twoPieces(
                distance: value - ideal.upperBound, kneeDistance: knee.value - ideal.upperBound,
                limitDistance: acceptable.upperBound - ideal.upperBound, kneeScore: knee.score)
        }
        let span = acceptable.upperBound - ideal.upperBound
        return span > 0 ? max(0, 1 - (value - ideal.upperBound) / span) : 0
    }

    /// The two-piece fall, by distance from the ideal's bound: 1 at 0, `kneeScore` at `kneeDistance`, 0 at
    /// `limitDistance`. The caller guarantees `0 < kneeDistance < limitDistance`.
    private static func twoPieces(
        distance: Double, kneeDistance: Double, limitDistance: Double, kneeScore: Double
    ) -> Double {
        if distance <= kneeDistance { return 1 - (1 - kneeScore) * distance / kneeDistance }
        return max(0, kneeScore * (limitDistance - distance) / (limitDistance - kneeDistance))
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
                return SoftScore.score(measurement.value, ideal: ideal, acceptable: acceptable, knee: measurement.knee)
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
        guard let knee else { return "\(text) (ideal \(describe(ideal)))" }
        return "\(text) (ideal \(describe(ideal)), \(format(knee.value)) scores \(format(knee.score, as: .ratio)))"
    }

    private func format(_ number: Double, as unit: Unit? = nil) -> String {
        switch unit ?? self.unit {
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
