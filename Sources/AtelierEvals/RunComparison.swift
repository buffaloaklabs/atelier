import Foundation

/// How two runs differ, model by model: `atelier eval compare <run> <run>` (spec section 9).
public struct ComparisonReport: Sendable, Equatable {
    /// One model and path, in either run.
    public struct ModelChange: Sendable, Equatable {
        public var model: String
        public var path: String
        /// The model's summary over the shared cases in each run, or nil when it is not in that run.
        public var before: ModelSummary?
        public var after: ModelSummary?
        /// Cases scored in both runs that failed before and pass now, sorted.
        public var nowPassing: [String]
        /// Cases scored in both runs that passed before and fail now, sorted.
        public var nowFailing: [String]

        public var passRateBefore: Double? { before?.passRate }
        public var passRateAfter: Double? { after?.passRate }
        public var meanSoftScoreBefore: Double? { before?.meanSoftScore }
        public var meanSoftScoreAfter: Double? { after?.meanSoftScore }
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
                "| \(change.model) | \(change.path) | \(passes(change.before)) → "
                    + "\(passes(change.after)) | \(passChange) | \(score(change.meanSoftScoreBefore)) → "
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

    /// Passes over cases scored, "nothing scored" when the model has outcomes but none of them are its doing, or
    /// "not in this run".
    private func passes(_ summary: ModelSummary?) -> String {
        guard let summary else { return "not in this run" }
        return summary.scored == 0 ? "nothing scored" : EvalMetrics.rateText(summary.passed, of: summary.scored)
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
        // Only outcomes that are the model's doing can flip: a transport or setup failure says nothing about it.
        let scored = { (outcome: CaseOutcome) in !outcome.transportFailed && !outcome.setupFailed }
        let passedBefore = Dictionary(
            a.filter(scored).map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
        let passedAfter = Dictionary(
            b.filter(scored).map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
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
                model: summary.model, path: summary.path, before: before[group], after: after[group],
                nowPassing: flips.filter(\.1).map(\.0),
                nowFailing: flips.filter { !$0.1 }.map(\.0))
        }
        return ComparisonReport(
            models: changes, casesOnlyInFirst: firstCases.subtracting(shared).sorted(),
            casesOnlyInSecond: secondCases.subtracting(shared).sorted(), sharedCases: shared.count)
    }
}
