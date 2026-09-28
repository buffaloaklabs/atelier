import AtelierCore
import Foundation

/// A rule report as text for a person: a header line, the hard failures, then the soft rules that lost score, most
/// lost first, each with its measurements in feet and inches and in meters.
public enum ReportFormatter {
    /// With `verbose`, every rule and every finding is listed, including passes and rules that do not apply.
    public static func text(_ report: RuleReport, room: Room, layout: Layout, verbose: Bool) -> String {
        var lines: [String] = []
        let verdict = report.isValid ? "VALID" : "INVALID"
        lines.append(
            "\(verdict) · soft score \(String(format: "%.2f", report.softScore)) · \(layout.name) (\(layout.id)) in "
                + "\(room.name) (\(room.id))")

        lines.append("")
        lines.append("Hard rules:")
        let hardSummaries = report.summaries.filter { $0.severity == .hard }
        let hardFailures = report.findings.filter { $0.severity == .hard && $0.status == .fail }
        if hardFailures.isEmpty && !verbose {
            lines.append("  Every hard rule passes.")
        }
        for summary in hardSummaries {
            let findings = report.findings.filter { $0.ruleID == summary.ruleID }
            let shown = verbose ? findings : findings.filter { $0.status == .fail }
            guard !shown.isEmpty else { continue }
            if verbose {
                lines.append("  \(summary.ruleID)  \(summary.name): \(word(summary.status))")
            }
            for finding in shown {
                let prefix = verbose ? "    " : "  "
                let name = verbose ? "" : "\(finding.ruleID) (\(summary.name)): "
                lines.append("\(prefix)\(word(finding.status)) \(name)\(finding.message)")
                lines += finding.measurements.map { "\(prefix)    \(describe($0))" }
            }
        }

        lines.append("")
        lines.append(verbose ? "Soft rules, most score lost first:" : "Soft rules that lost score, most first:")
        let soft = report.summaries.compactMap { summary -> (summary: RuleSummary, lost: Double)? in
            guard let weight = summary.severity.weight else { return nil }
            let lost = summary.score.map { weight * (1 - $0) } ?? 0
            return (summary, lost)
        }
        // A stable sort: ties keep catalog order.
        let ordered = soft.enumerated().sorted { first, second in
            first.element.lost != second.element.lost
                ? first.element.lost > second.element.lost : first.offset < second.offset
        }.map(\.element)
        let losing = ordered.filter { $0.lost > 0.00005 }
        if losing.isEmpty && !verbose {
            lines.append("  No soft rule lost score.")
        }
        for (summary, lost) in verbose ? ordered : losing {
            let weight = summary.severity.weight ?? 0
            let score = summary.score.map { String(format: "%.2f", $0) } ?? "n/a"
            lines.append(
                "  \(summary.ruleID)  \(summary.name): score \(score) × weight \(number(weight)), lost "
                    + String(format: "%.2f", lost))
            let findings = report.findings.filter { $0.ruleID == summary.ruleID }
            let shown = verbose ? findings : findings.filter { ($0.score ?? 1) < 0.99995 }
            for finding in shown {
                let score = finding.score.map { " (\(String(format: "%.2f", $0)))" } ?? ""
                lines.append("    \(word(finding.status))\(score) \(finding.message)")
                lines += finding.measurements.map { "        \(describe($0))" }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// `name: value; ideal …; acceptable …`, lengths in feet and inches with meters in parentheses.
    static func describe(_ measurement: AtelierCore.Measurement) -> String {
        var parts = ["\(measurement.name): \(value(measurement.value, measurement.unit))"]
        if let ideal = measurement.ideal {
            parts.append("ideal \(range(ideal, measurement.unit))")
        }
        if let acceptable = measurement.acceptable {
            parts.append("acceptable \(range(acceptable, measurement.unit))")
        }
        return parts.joined(separator: "; ")
    }

    static func value(_ value: Double, _ unit: AtelierCore.Measurement.Unit) -> String {
        switch unit {
        case .meters: "\(Length.feetAndInches(value)) (\(String(format: "%.2f", value)) m)"
        case .degrees: "\(number(value))°"
        case .ratio: String(format: "%.2f", value)
        }
    }

    static func range(_ range: ClosedRange<Double>, _ unit: AtelierCore.Measurement.Unit) -> String {
        let low = range.lowerBound.isFinite ? range.lowerBound : nil
        let high = range.upperBound.isFinite ? range.upperBound : nil
        switch (low, high) {
        case (let low?, let high?):
            if unit == .meters {
                return "\(Length.feetAndInches(low)) to \(Length.feetAndInches(high)) "
                    + "(\(String(format: "%.2f", low)) to \(String(format: "%.2f", high)) m)"
            }
            return "\(value(low, unit)) to \(value(high, unit))"
        case (let low?, nil): return "at least \(value(low, unit))"
        case (nil, let high?): return "at most \(value(high, unit))"
        case (nil, nil): return "any"
        }
    }

    static func word(_ status: RuleFinding.Status) -> String {
        switch status {
        case .pass: "pass"
        case .fail: "FAIL"
        case .notApplicable: "n/a"
        }
    }

    /// Up to two decimals, without trailing zeros.
    static func number(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
