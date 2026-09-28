import Foundation

/// The short summary of a notable run that is committed under `docs/evals/` (spec section 9).
public enum EvalSummaryDocument {
    /// A title, what was run, one table row per model and path, and the hard failures by rule.
    public static func markdown(run: RunInfo, summaries: [ModelSummary]) -> String {
        let rooms = Set(run.cases.map(\.room)).count
        var lines = [
            "# Eval run \(run.name)",
            "",
            "Started \(run.startedAt.formatted(.iso8601)). \(run.cases.count) cases in \(rooms) fixture rooms; plan "
                + "image \(run.attachPlanImage ? "attached" : "not attached").",
            "",
            "| Model | Path | Cases | Pass rate | Hard-valid | Coverage | Mean soft score | Median latency | "
                + "Mean tokens in / out | Errors |",
            "|---|---|---|---|---|---|---|---|---|---|",
        ]
        for summary in summaries {
            lines.append(
                "| \(summary.model) | \(summary.path) | \(summary.cases) | \(percent(summary.passRate)) | "
                    + "\(percent(summary.hardValidRate)) | \(percent(summary.coverageRate)) | "
                    + "\(summary.meanSoftScore.map { String(format: "%.2f", $0) } ?? "—") | "
                    + "\(summary.medianLatencySeconds.map { String(format: "%.1f s", $0) } ?? "—") | "
                    + "\(Int(summary.meanInputTokens.rounded())) / \(Int(summary.meanOutputTokens.rounded())) | "
                    + "\(summary.errors) |")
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

    private static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }
}
