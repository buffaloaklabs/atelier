import Foundation

/// How two runs differ, model by model: `atelier eval compare <run> <run>` (spec section 9).
public struct ComparisonReport: Sendable, Equatable {
    /// One model, path and profile, in either run.
    public struct ModelChange: Sendable, Equatable {
        public var model: String
        public var path: String
        /// The profile the cases were run under; `nil` for none.
        public var profileID: String?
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
    /// Whether the two runs used the same prompt, as their `run.json` records say, or nil when the runs were not given.
    public var promptNote: String?
    /// A warning when the two runs took different paths (`RunInfo.path`), or nil when they took the same one or the
    /// runs were not given.
    public var pathNote: String?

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
                "| \(change.model) | \(change.path)\(change.profileID.map { ", profile \($0)" } ?? "") | "
                    + "\(passes(change.before)) → "
                    + "\(passes(change.after)) | \(passChange) | \(score(change.meanSoftScoreBefore)) → "
                    + "\(score(change.meanSoftScoreAfter)) | \(softChange) |")
        }
        let flipped = models.filter { !$0.nowPassing.isEmpty || !$0.nowFailing.isEmpty }
        lines.insert(
            "Compared the \(sharedCases) cases in both runs; left out \(casesOnlyInFirst.count) only in the first run and "
                + "\(casesOnlyInSecond.count) only in the second.", at: 0)
        lines.insert("", at: 1)
        let notes = [pathNote, promptNote].compactMap { $0 }
        if !notes.isEmpty {
            lines.insert(contentsOf: notes.flatMap { [$0, ""] }, at: 2)
        }
        lines += ["", flipped.isEmpty ? "No case changed between pass and fail." : "Cases that flipped:"]
        for change in flipped {
            var parts: [String] = []
            if !change.nowPassing.isEmpty { parts.append("now passing: \(change.nowPassing.joined(separator: ", "))") }
            if !change.nowFailing.isEmpty { parts.append("now failing: \(change.nowFailing.joined(separator: ", "))") }
            let profile = change.profileID.map { ", profile \($0)" } ?? ""
            lines.append("- \(change.model) (\(change.path)\(profile)): \(parts.joined(separator: "; "))")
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
    /// a case added to or dropped from the suite does not move the rates. Given the runs' `run.json` records, the report
    /// also says whether the two used the same prompt, and warns when they took different paths.
    public static func compare(
        _ first: [CaseOutcome],
        _ second: [CaseOutcome],
        firstRun: RunInfo? = nil,
        secondRun: RunInfo? = nil
    ) -> ComparisonReport {
        let firstCases = Set(first.map(\.caseID))
        let secondCases = Set(second.map(\.caseID))
        let shared = firstCases.intersection(secondCases)
        let a = first.filter { shared.contains($0.caseID) }
        let b = second.filter { shared.contains($0.caseID) }
        let before = Dictionary(uniqueKeysWithValues: EvalMetrics.summarize(a).map { (group($0), $0) })
        let after = Dictionary(uniqueKeysWithValues: EvalMetrics.summarize(b).map { (group($0), $0) })
        // Only outcomes that are the model's doing can flip: a transport or setup failure says nothing about it.
        let scored = { (outcome: CaseOutcome) in outcome.countsForModel }
        let passedBefore = Dictionary(
            a.filter(scored).map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
        let passedAfter = Dictionary(
            b.filter(scored).map { ($0.key, $0.passed) }, uniquingKeysWith: { _, last in last })
        let groups = Set(before.keys).union(after.keys).sorted()
        let changes = groups.map { group -> ComparisonReport.ModelChange in
            let summary = before[group] ?? after[group]!
            let cases = Set(a.filter { Self.group($0) == group }.map(\.caseID))
                .intersection(b.filter { Self.group($0) == group }.map(\.caseID)).sorted()
            let flips = cases.compactMap { caseID -> (String, Bool)? in
                let key = CaseOutcome.key(
                    caseID: caseID, model: summary.model, path: summary.path, profileID: summary.profileID)
                guard let was = passedBefore[key], let now = passedAfter[key], was != now else { return nil }
                return (caseID, now)
            }
            return ComparisonReport.ModelChange(
                model: summary.model, path: summary.path, profileID: summary.profileID, before: before[group],
                after: after[group],
                nowPassing: flips.filter(\.1).map(\.0),
                nowFailing: flips.filter { !$0.1 }.map(\.0))
        }
        return ComparisonReport(
            models: changes, casesOnlyInFirst: firstCases.subtracting(shared).sorted(),
            casesOnlyInSecond: secondCases.subtracting(shared).sorted(), sharedCases: shared.count,
            promptNote: promptNote(firstRun, secondRun, sharedCases: shared),
            pathNote: pathNote(firstRun, secondRun))
    }

    /// The model, path and profile an outcome or a summary belongs to, as one string.
    private static func group(_ outcome: CaseOutcome) -> String {
        "\(outcome.model)|\(outcome.path)|\(outcome.profileID ?? "")"
    }

    private static func group(_ summary: ModelSummary) -> String {
        "\(summary.model)|\(summary.path)|\(summary.profileID ?? "")"
    }

    /// One sentence when two runs took different paths, from their `run.json` records.
    static func pathNote(_ first: RunInfo?, _ second: RunInfo?) -> String? {
        guard let first, let second, first.path != second.path else { return nil }
        return "Warning: the first run took the \(first.path) path and the second the \(second.path) path, so a "
            + "change may come from the path: its prompt, and who places the items."
    }

    /// One sentence on whether two runs used the same prompt, from their prompt records.
    static func promptNote(_ first: RunInfo?, _ second: RunInfo?, sharedCases: Set<String>) -> String? {
        guard let first, let second else { return nil }
        let short = { (digest: String) in "`\(PromptRecord.short(digest))`" }
        var unrecorded: [String] = []
        if first.prompts.isEmpty { unrecorded.append("The first run") }
        if second.prompts.isEmpty { unrecorded.append("The second run") }
        if !unrecorded.isEmpty {
            let who = unrecorded.count == 2 ? "Neither run" : unrecorded[0]
            return unrecorded.count == 2
                ? "\(who) recorded its prompt, so whether they used the same prompt is unknown."
                : "\(who) did not record its prompt, so whether the two used the same prompt is unknown."
        }
        var mixed: [String] = []
        if first.prompts.count > 1 { mixed.append("the first") }
        if second.prompts.count > 1 { mixed.append("the second") }
        if !mixed.isEmpty {
            return "Warning: \(mixed.joined(separator: " and ")) run mixes outcomes from more than one prompt, so a "
                + "change may come from the prompt."
        }
        let (a, b) = (first.prompts[0], second.prompts[0])
        let cases = a.casesDiffering(from: b).filter(sharedCases.contains)
        if a.templateDigest != b.templateDigest {
            return "Warning: the two runs used different prompts (template \(short(a.templateDigest)) and "
                + "\(short(b.templateDigest))), so a change may come from the prompt."
        }
        if !cases.isEmpty {
            return
                "Warning: the two runs used different prompts for \(cases.joined(separator: ", ")), so a change there "
                + "may come from the prompt."
        }
        return "Both runs used the same prompt (template \(short(a.templateDigest)))."
    }
}
