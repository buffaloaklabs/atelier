import Foundation

/// One model's results on one path, under one design profile, across a run's cases (spec section 9's metrics).
///
/// The rates are over the outcomes that are the model's doing (`scored`, `CaseOutcome.countsForModel`): layouts it
/// produced, answers it got wrong, and calls that ran to the time limit. Final transport failures and setup failures
/// say nothing about the model, so they are left out of every rate and counted in `transportErrors` and `setupErrors`,
/// and so are cases a usage limit stopped (`stoppedByLimit`).
public struct ModelSummary: Codable, Sendable, Equatable {
    public var model: String
    public var path: String
    /// The design profile the cases were run under; `nil`, and absent from an encoding, for none.
    public var profileID: String? = nil
    /// Cases attempted.
    public var cases: Int
    /// Cases whose outcome is the model's doing: a layout, an `answer` failure or a `timeout`. The denominator of every
    /// rate.
    public var scored: Int
    /// Cases that produced a layout.
    public var generated: Int
    public var passed: Int
    /// Layouts with no hard failure.
    public var hardValid: Int
    /// Layouts that cover the required zones and kinds.
    public var covered: Int
    /// Cases whose call failed in transport after its retry.
    public var transportErrors: Int
    /// Cases the harness or the request could not run.
    public var setupErrors: Int
    /// Cases whose call ran to the time limit; counted in `scored`, as neither generated nor passed.
    public var timeouts: Int
    /// Cases the vendor's usage limit stopped: the call that hit it and the cases not run after it.
    public var stoppedByLimit: Int
    /// `passed / scored`, or nil when nothing was scored; likewise the other rates.
    public var passRate: Double?
    public var generatedRate: Double?
    public var hardValidRate: Double?
    public var coverageRate: Double?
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
    /// The mean share of its profile's targets each hard-valid layout meets (`ProfileFit.share`), over those that have
    /// one; `nil` when none has, as under no profile.
    public var meanFitShare: Double? = nil
}

public enum EvalMetrics {
    /// One summary per model, path and profile, sorted by model, then path, then profile (no profile first).
    public static func summarize(_ outcomes: [CaseOutcome]) -> [ModelSummary] {
        let groups = Dictionary(grouping: outcomes) {
            GroupKey(model: $0.model, path: $0.path, profileID: $0.profileID)
        }
        return groups.keys.sorted {
            ($0.model, $0.path, $0.profileID ?? "") < ($1.model, $1.path, $1.profileID ?? "")
        }.map { key in
            summary(key: key, outcomes: groups[key]!)
        }
    }

    /// A count with its denominator and share, such as `9 of 14 (64%)`, or `0 of 0` when there is nothing to count.
    public static func rateText(_ count: Int, of total: Int) -> String {
        total == 0
            ? "0 of 0" : "\(count) of \(total) (\(String(format: "%.0f%%", Double(count) / Double(total) * 100)))"
    }

    private struct GroupKey: Hashable {
        var model: String
        var path: String
        var profileID: String?
    }

    private static func summary(key: GroupKey, outcomes: [CaseOutcome]) -> ModelSummary {
        let scored = outcomes.filter(\.countsForModel)
        let generated = scored.filter(\.generated)
        let valid = scored.filter(\.hardValid)
        let passed = scored.filter(\.passed).count
        let covered = scored.filter { $0.requiredZonesCovered && $0.requiredKindsPresent }.count
        var failures: [String: Int] = [:]
        for outcome in outcomes {
            failures.merge(outcome.hardFailuresByRule, uniquingKeysWith: +)
        }
        func rate(_ count: Int) -> Double? {
            scored.isEmpty ? nil : Double(count) / Double(scored.count)
        }
        func mean(_ values: [Double]) -> Double? {
            values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        return ModelSummary(
            model: key.model, path: key.path, profileID: key.profileID, cases: outcomes.count, scored: scored.count,
            generated: generated.count,
            passed: passed, hardValid: valid.count, covered: covered,
            transportErrors: outcomes.filter(\.transportFailed).count,
            setupErrors: outcomes.filter(\.setupFailed).count, timeouts: outcomes.filter(\.timedOut).count,
            stoppedByLimit: outcomes.filter(\.limitStopped).count,
            passRate: rate(passed), generatedRate: rate(generated.count), hardValidRate: rate(valid.count),
            coverageRate: rate(covered), meanSoftScore: mean(valid.compactMap(\.softScore)),
            hardFailuresByRule: failures, medianLatencySeconds: median(generated.map(\.record.latencySeconds)),
            meanInputTokens: mean(generated.map { Double($0.record.inputTokens) }) ?? 0,
            meanOutputTokens: mean(generated.map { Double($0.record.outputTokens) }) ?? 0,
            meanReasoningTokens: mean(generated.map { Double($0.record.reasoningTokens) }) ?? 0,
            meanFitShare: mean(valid.compactMap { $0.fit?.share }))
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
