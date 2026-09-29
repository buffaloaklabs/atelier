import Foundation

/// The short summary of a notable run that is committed under `docs/evals/` (spec section 9).
public enum EvalSummaryDocument {
    /// A title, what was run and with which prompt, one table row per model and path, and the hard failures by rule.
    public static func markdown(run: RunInfo, summaries: [ModelSummary]) -> String {
        let rooms = Set(run.cases.map(\.room)).count
        var lines = [
            "# Eval run \(run.name)",
            "",
            "Started \(run.startedAt.formatted(.iso8601)). \(run.cases.count) cases in \(rooms) fixture rooms; plan "
                + "image \(run.attachPlanImage ? "attached" : "not attached").",
            "",
            promptLine(run),
            "",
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
                summary.model, summary.path, "\(summary.cases)",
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
                lines.append("- \(summary.model) (\(summary.path)): \(failures)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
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
