import Foundation

/// How two runs differ, model by model: `atelier eval compare <run> <run>` (spec section 9).
public struct ComparisonReport: Sendable, Equatable {
    /// One model and path, in either run.
    public struct ModelChange: Sendable, Equatable {
        public var model: String
        public var path: String
        /// Nil when the model is not in that run.
        public var passRateBefore: Double?
        public var passRateAfter: Double?
        public var meanSoftScoreBefore: Double?
        public var meanSoftScoreAfter: Double?
        /// Cases in both runs that failed before and pass now, sorted.
        public var nowPassing: [String]
        /// Cases in both runs that passed before and fail now, sorted.
        public var nowFailing: [String]
    }

    public var models: [ModelChange]
    /// Cases only the first run has, left out of the comparison, sorted.
    public var casesOnlyInFirst: [String]
    /// Cases only the second run has, left out of the comparison, sorted.
    public var casesOnlyInSecond: [String]
    /// How many cases both runs have.
    public var sharedCases: Int

    /// A table of each model's pass rate and mean soft score before and after, then the cases that flipped.
    public var markdown: String {
        var lines = [
            "| Model | Path | Pass rate | Change | Mean soft score | Change |",
            "|---|---|---|---|---|---|",
        ]
        for change in models {
            let passChange = difference(change.passRateBefore, change.passRateAfter) {
                String(format: "%+.0f pts", $0 * 100)
            }
            let softChange = difference(change.meanSoftScoreBefore, change.meanSoftScoreAfter) {
                String(format: "%+.2f", $0)
            }
            lines.append(
                "| \(change.model) | \(change.path) | \(percent(change.passRateBefore)) → "
                    + "\(percent(change.passRateAfter)) | \(passChange) | \(score(change.meanSoftScoreBefore)) → "
                    + "\(score(change.meanSoftScoreAfter)) | \(softChange) |")
        }
        let flipped = models.filter { !$0.nowPassing.isEmpty || !$0.nowFailing.isEmpty }
        lines.insert(
            "Compared the \(sharedCases) cases in both runs; left out \(casesOnlyInFirst.count) only in the first run and "
                + "\(casesOnlyInSecond.count) only in the second.", at: 0)
        lines.insert("", at: 1)
        lines += ["", flipped.isEmpty ? "No case changed between pass and fail." : "Cases that flipped:"]
        for change in flipped {
            var parts: [String] = []
            if !change.nowPassing.isEmpty { parts.append("now passing: \(change.nowPassing.joined(separator: ", "))") }
            if !change.nowFailing.isEmpty { parts.append("now failing: \(change.nowFailing.joined(separator: ", "))") }
            lines.append("- \(change.model) (\(change.path)): \(parts.joined(separator: "; "))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private func percent(_ value: Double?) -> String {
        value.map { String(format: "%.0f%%", $0 * 100) } ?? "—"
    }

    private func score(_ value: Double?) -> String {
        value.map { String(format: "%.2f", $0) } ?? "—"
    }

    private func difference(_ before: Double?, _ after: Double?, format: (Double) -> String) -> String {
        guard let before, let after else { return "—" }
        return format(after - before)
    }
}

public enum RunComparison {
    /// The change from run `a` to run `b`, for every model and path in either, over only the cases both runs have, so
    /// a case added to or dropped from the suite does not move the rates.
    public static func compare(_ first: [CaseOutcome], _ second: [CaseOutcome]) -> ComparisonReport {
        let firstCases = Set(first.map(\.caseID))
        let secondCases = Set(second.map(\.caseID))
        let shared = firstCases.intersection(secondCases)
        let a = first.filter { shared.contains($0.caseID) }
        let b = second.filter { shared.contains($0.caseID) }
        let before = Dictionary(uniqueKeysWithValues: EvalMetrics.summarize(a).map { ("\($0.model)|\($0.path)", $0) })
        let after = Dictionary(uniqueKeysWithValues: EvalMetrics.summarize(b).map { ("\($0.model)|\($0.path)", $0) })
        let passedBefore = Dictionary(a.map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
        let passedAfter = Dictionary(b.map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
        let groups = Set(before.keys).union(after.keys).sorted()
        let changes = groups.map { group -> ComparisonReport.ModelChange in
            let summary = before[group] ?? after[group]!
            let cases = Set(a.filter { "\($0.model)|\($0.path)" == group }.map(\.caseID))
                .intersection(b.filter { "\($0.model)|\($0.path)" == group }.map(\.caseID)).sorted()
            let flips = cases.compactMap { caseID -> (String, Bool)? in
                let key = CaseOutcome.key(caseID: caseID, model: summary.model, path: summary.path)
                guard let was = passedBefore[key], let now = passedAfter[key], was != now else { return nil }
                return (caseID, now)
            }
            return ComparisonReport.ModelChange(
                model: summary.model, path: summary.path, passRateBefore: before[group]?.passRate,
                passRateAfter: after[group]?.passRate, meanSoftScoreBefore: before[group]?.meanSoftScore,
                meanSoftScoreAfter: after[group]?.meanSoftScore, nowPassing: flips.filter(\.1).map(\.0),
                nowFailing: flips.filter { !$0.1 }.map(\.0))
        }
        return ComparisonReport(
            models: changes, casesOnlyInFirst: firstCases.subtracting(shared).sorted(),
            casesOnlyInSecond: secondCases.subtracting(shared).sorted(), sharedCases: shared.count)
    }
}
