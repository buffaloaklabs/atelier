import Foundation

/// The short summary of a notable run that is committed under `docs/evals/` (spec section 9).
public enum EvalSummaryDocument {
    /// A title, what was run and with which prompt, one table row per model and path, and the hard failures by rule.
    public static func markdown(run: RunInfo, summaries: [ModelSummary]) -> String {
        markdown(runs: [run], summaries: summaries)
    }

    /// `markdown(run:summaries:)` over several runs pooled (`RunPooling`), whose summaries count every sample. One run
    /// reads as `markdown(run:summaries:)` always has.
    ///
    /// Given `profile` (a profile's ID, or `RunInfo.noProfile`), the summaries are those of the outcomes made under
    /// that profile alone (`RunPooling.pool(_:profile:)`), and the document says so after its prompt line, with the
    /// profile sets the runs were made with, so a filtered table names what it left out.
    public static func markdown(runs: [RunInfo], summaries: [ModelSummary], profile: String? = nil) -> String {
        guard let run = runs.first else { return "# Eval runs\n\nNo runs.\n" }
        var lines: [String]
        if runs.count == 1 {
            let rooms = Set(run.cases.map(\.room)).count
            lines = [
                "# Eval run \(run.name)",
                "",
                "Started \(run.startedAt.formatted(.iso8601)). \(run.cases.count) cases in \(rooms) fixture rooms; "
                    + "plan image \(run.attachPlanImage ? "attached" : "not attached").",
                "",
                promptLine(run),
                "",
            ]
        } else {
            let cases = Set(runs.flatMap { $0.cases.map(\.id) })
            let rooms = Set(runs.flatMap { $0.cases.map(\.room) }).count
            let starts = runs.map(\.startedAt)
            let images = Set(runs.map(\.attachPlanImage))
            let image =
                images.count > 1 ? "attached in some runs only" : (run.attachPlanImage ? "attached" : "not attached")
            lines = [
                "# Eval runs \(runs.map(\.name).joined(separator: ", "))",
                "",
                "\(runs.count) runs pooled, started from \(starts.min()!.formatted(.iso8601)) to "
                    + "\(starts.max()!.formatted(.iso8601)); every sample counts. \(cases.count) cases in \(rooms) "
                    + "fixture rooms; plan image \(image).",
                "",
                pooledPromptLine(runs),
                "",
            ]
        }
        // Pooled runs share their settings (`RunPooling`), so the first run's stand for all.
        if let settings = settingsLine(run) { lines += [settings, ""] }
        if let profile {
            let what = profile == RunInfo.noProfile ? "made with no profile" : "made under the profile `\(profile)`"
            let sets = runs.map { "\($0.name): \($0.profileSet.joined(separator: ", "))" }.joined(separator: "; ")
            lines += [
                "Filtered by profile: only the outcomes \(what) are counted. The runs were made with these profiles: "
                    + "\(sets).",
                "",
            ]
        }
        lines += [
            "Rates count only the outcomes that are the model's doing: its layouts, its unusable answers and its calls "
                + "that ran to the time limit (Timeouts). Transport and setup errors, and cases a usage limit stopped, are "
                + "counted apart.",
            "",
            "| Model | Path | Cases | Passed | Generated | Hard-valid | Coverage | Mean soft score | Median latency | "
                + "Mean tokens in / out | Timeouts | Transport errors | Setup errors | Usage limit |",
            "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|",
        ]
        for summary in summaries {
            let cells = [
                summary.model, summary.path + (summary.profileID.map { ", profile \($0)" } ?? ""),
                "\(summary.cases)",
                EvalMetrics.rateText(summary.passed, of: summary.scored),
                EvalMetrics.rateText(summary.generated, of: summary.scored),
                EvalMetrics.rateText(summary.hardValid, of: summary.scored),
                EvalMetrics.rateText(summary.covered, of: summary.scored),
                summary.meanSoftScore.map { String(format: "%.2f", $0) } ?? "—",
                summary.medianLatencySeconds.map { String(format: "%.1f s", $0) } ?? "—",
                "\(Int(summary.meanInputTokens.rounded())) / \(Int(summary.meanOutputTokens.rounded()))",
                "\(summary.timeouts)", "\(summary.transportErrors)", "\(summary.setupErrors)",
                "\(summary.stoppedByLimit)",
            ]
            lines.append("| " + cells.joined(separator: " | ") + " |")
        }
        let failing = summaries.filter { !$0.hardFailuresByRule.isEmpty }
        if !failing.isEmpty {
            lines += ["", "Hard failures by rule:", ""]
            for summary in failing {
                let failures = summary.hardFailuresByRule.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
                    .map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
                let profile = summary.profileID.map { ", profile \($0)" } ?? ""
                lines.append("- \(summary.model) (\(summary.path)\(profile)): \(failures)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// What the designer was asked for besides furniture and told of the room, `nil` when it was neither (decision 1508).
    static func settingsLine(_ run: RunInfo) -> String? {
        let settings = [
            (run.usesCoverings, "window coverings"), (run.usesAppearance, "the room's appearance"),
            (run.usesFinishes, "wall and floor finishes"),
        ].filter(\.0).map(\.1)
        return settings.isEmpty ? nil : "Settings on: \(settings.joined(separator: ", "))."
    }

    /// Which prompt pooled runs used. `RunPooling` has checked that their latest records agree, so the first run's
    /// stands for all; runs that recorded none are pooled on their names and dates alone.
    static func pooledPromptLine(_ runs: [RunInfo]) -> String {
        guard let run = runs.first(where: { !$0.prompts.isEmpty }) else {
            return "None of these \(runs.count) runs recorded its prompt or its cases' checks, so they are pooled on "
                + "their names and dates: they are taken to share one prompt and one set of checks."
        }
        return "Latest prompt of each run: "
            + promptLine(
                RunInfo(
                    name: run.name, startedAt: run.startedAt, models: run.models, cases: run.cases,
                    attachPlanImage: run.attachPlanImage, prompts: run.prompts.suffix(1)))
    }

    /// Which prompt the run used and the commit it was built from, as far as `run.json` records them.
    static func promptLine(_ run: RunInfo) -> String {
        guard !run.prompts.isEmpty else { return "The run did not record its prompt." }
        let parts = run.prompts.map { prompt in
            "Prompt template `\(PromptRecord.short(prompt.templateDigest))`, "
                + (prompt.commit.map { "built from commit `\($0)`." } ?? "built from an unknown commit.")
        }
        guard parts.count > 1 else { return parts[0] }
        return "The run mixes outcomes from \(parts.count) prompts, in order: " + parts.joined(separator: " ")
    }
}
