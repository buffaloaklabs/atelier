import Foundation

/// One model's results on one path across a run's cases (spec section 9's metrics).
public struct ModelSummary: Codable, Sendable, Equatable {
    public var model: String
    public var path: String
    /// Cases attempted.
    public var cases: Int
    /// Cases that produced a layout.
    public var generated: Int
    public var passed: Int
    /// Cases whose call failed in transport (not the model's answer), after any retry.
    public var errors: Int
    /// `passed / cases`.
    public var passRate: Double
    /// Layouts with no hard failure, over all cases attempted.
    public var hardValidRate: Double
    /// Layouts that cover the required zones and kinds, over all cases attempted.
    public var coverageRate: Double
    /// The mean soft score of the hard-valid layouts, or nil when there are none.
    public var meanSoftScore: Double?
    /// Failing hard findings, by rule, summed over the cases.
    public var hardFailuresByRule: [String: Int]
    /// The median latency of the calls that produced a layout, or nil when none did.
    public var medianLatencySeconds: Double?
    /// Mean tokens over the calls that produced a layout; 0 when none did.
    public var meanInputTokens: Double
    public var meanOutputTokens: Double
    public var meanReasoningTokens: Double

    public init(
        model: String,
        path: String,
        cases: Int,
        generated: Int,
        passed: Int,
        errors: Int,
        passRate: Double,
        hardValidRate: Double,
        coverageRate: Double,
        meanSoftScore: Double?,
        hardFailuresByRule: [String: Int],
        medianLatencySeconds: Double?,
        meanInputTokens: Double,
        meanOutputTokens: Double,
        meanReasoningTokens: Double
    ) {
        self.model = model
        self.path = path
        self.cases = cases
        self.generated = generated
        self.passed = passed
        self.errors = errors
        self.passRate = passRate
        self.hardValidRate = hardValidRate
        self.coverageRate = coverageRate
        self.meanSoftScore = meanSoftScore
        self.hardFailuresByRule = hardFailuresByRule
        self.medianLatencySeconds = medianLatencySeconds
        self.meanInputTokens = meanInputTokens
        self.meanOutputTokens = meanOutputTokens
        self.meanReasoningTokens = meanReasoningTokens
    }
}

public enum EvalMetrics {
    /// One summary per model and path, sorted by model, then path.
    public static func summarize(_ outcomes: [CaseOutcome]) -> [ModelSummary] {
        let groups = Dictionary(grouping: outcomes) { GroupKey(model: $0.model, path: $0.path) }
        return groups.keys.sorted { ($0.model, $0.path) < ($1.model, $1.path) }.map { key in
            summary(key: key, outcomes: groups[key]!)
        }
    }

    private struct GroupKey: Hashable {
        var model: String
        var path: String
    }

    private static func summary(key: GroupKey, outcomes: [CaseOutcome]) -> ModelSummary {
        let count = Double(outcomes.count)
        let generated = outcomes.filter(\.generated)
        let valid = outcomes.filter(\.hardValid)
        var failures: [String: Int] = [:]
        for outcome in outcomes {
            failures.merge(outcome.hardFailuresByRule, uniquingKeysWith: +)
        }
        func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return ModelSummary(
            model: key.model, path: key.path, cases: outcomes.count, generated: generated.count,
            passed: outcomes.filter(\.passed).count, errors: outcomes.filter(\.transportFailed).count,
            passRate: Double(outcomes.filter(\.passed).count) / count, hardValidRate: Double(valid.count) / count,
            coverageRate: Double(outcomes.filter { $0.requiredZonesCovered && $0.requiredKindsPresent }.count) / count,
            meanSoftScore: mean(valid.compactMap(\.softScore)), hardFailuresByRule: failures,
            medianLatencySeconds: median(generated.map(\.record.latencySeconds)),
            meanInputTokens: mean(generated.map { Double($0.record.inputTokens) }) ?? 0,
            meanOutputTokens: mean(generated.map { Double($0.record.outputTokens) }) ?? 0,
            meanReasoningTokens: mean(generated.map { Double($0.record.reasoningTokens) }) ?? 0)
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
