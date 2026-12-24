import AtelierCore
import Foundation

/// A rule report as text: a header line, under a profile one line per deferred finding, the hard failures, then the
/// soft rules that lost score, most lost first, each with its measurements.
///
/// For a person (`Units.feetAndInches`, the default) each finding gives its message, and each length is in feet and
/// inches with meters beside it. For a model (`Units.meters`) every length is in meters alone, as the model answers in
/// them: a finding's message, which states its lengths in feet and inches, is left out, and the finding names the
/// items, openings and features it is about instead, so the only numbers are its score and measurements.
///
/// A finding the owner ignored is neither a failure nor score lost. For a model, one line each names them after the
/// deferral lines (`acceptedLines(_:)`), with no measurement, note or date (decision 1410). For a person, the header
/// adds how many are ignored and the score and verdict without ignores, and an "Ignored:" block ends the report, with
/// each one's value now, the day it was ignored and the owner's note, and each that came back because it got worse
/// (decision 1411).
public enum ReportFormatter {
    /// How lengths are written.
    public enum Units: Sendable {
        /// Feet and inches with meters beside them, and each finding's message: for a person.
        case feetAndInches
        /// Meters alone, and no message: for a model.
        case meters
    }

    /// How many findings are ignored, and the score and verdict without them: "1 ignored, soft score 0.82 and INVALID
    /// without them"; `nil` for a report whose layout ignores nothing. For a person, never a model.
    public static func ignoredSummary(_ report: RuleReport) -> String? {
        guard let ignores = report.ignores, let score = report.softScoreWithoutIgnores,
            let isValid = report.isValidWithoutIgnores
        else { return nil }
        return "\(ignores.filter { $0.outcome == .ignored }.count) ignored, soft score "
            + "\(String(format: "%.2f", score)) and \(isValid ? "VALID" : "INVALID") without them"
    }

    /// With `verbose`, every rule and every finding is listed, including passes and rules that do not apply. The day a
    /// finding was ignored is printed in `timeZone`.
    public static func text(
        _ report: RuleReport, room: Room, layout: Layout, verbose: Bool, units: Units = .feetAndInches,
        timeZone: TimeZone = .current
    ) -> String {
        var lines: [String] = []
        let verdict = report.isValid ? "VALID" : "INVALID"
        var profile = ""
        if let id = report.profileID {
            let without = report.softScoreWithoutDeferrals.map { String(format: "%.2f", $0) } ?? "n/a"
            profile = " · profile \(id), \(without) without deferrals"
        }
        let ignored = units == .feetAndInches ? ignoredSummary(report).map { " · \($0)" } ?? "" : ""
        // A model's prompt holds this text, so what a person or a file named is cleaned for it (decision 1501).
        func shown(_ name: String) -> String { units == .meters ? QuotedName.id(name) : name }
        lines.append(
            "\(verdict) · soft score \(String(format: "%.2f", report.softScore))\(profile)\(ignored) · "
                + "\(shown(layout.name)) (\(shown(layout.id))) in \(shown(room.name)) (\(shown(room.id)))")
        for deferral in report.deferrals ?? [] {
            lines.append(shown(deferralLine(deferral)))
        }
        if units == .meters { lines += acceptedLines(report) }

        // An ignored finding is listed only to a person who asks for every finding.
        let listsIgnored = verbose && units == .feetAndInches
        lines.append("")
        lines.append("Hard rules:")
        let hardSummaries = report.summaries.filter { $0.severity == .hard }
        let hardFailures = report.findings.filter { $0.severity == .hard && $0.status == .fail }
        if hardFailures.isEmpty && !verbose {
            let setsAside = report.findings.contains { $0.severity == .hard && $0.status == .ignored }
            let aside = units == .meters ? "what the owner accepted" : "what is ignored"
            lines.append("  Every hard rule passes\(setsAside ? " but for \(aside)" : "").")
        }
        for summary in hardSummaries {
            let findings = report.findings.filter {
                $0.ruleID == summary.ruleID && (listsIgnored || $0.status != .ignored)
            }
            let shown = verbose ? findings : findings.filter { $0.status == .fail }
            guard !shown.isEmpty else { continue }
            if verbose {
                lines.append("  \(summary.ruleID)  \(summary.name): \(word(summary.status))")
            }
            for finding in shown {
                let prefix = verbose ? "    " : "  "
                let name = verbose ? "" : "\(finding.ruleID) (\(summary.name)): "
                lines.append("\(prefix)\(word(finding.status)) \(name)\(subject(finding, units))")
                lines += finding.measurements.map { "\(prefix)    \(describe($0, units))" }
            }
        }

        lines.append("")
        lines.append(verbose ? "Soft rules, most score lost first:" : "Soft rules that lost score, most first:")
        let soft = report.summaries.compactMap { summary -> (summary: RuleSummary, lost: Double)? in
            guard let weight = summary.severity.weight else { return nil }
            // A rule deferred in part counts at its weight times the share not deferred.
            let share =
                summary.status == .deferred ? report.deferrals?.first { $0.ruleID == summary.ruleID }?.share : nil
            let lost = summary.score.map { weight * (1 - (share ?? 0)) * (1 - $0) } ?? 0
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
            let share = report.deferrals?.first { $0.ruleID == summary.ruleID }?.share
            if summary.status == .deferred, summary.score == nil {
                // Every applicable finding was left to the profile, so the rule has no score and lost none.
                lines.append("  \(summary.ruleID)  \(summary.name): deferred × weight \(number(weight)), lost 0.00")
            } else if summary.status == .ignored {
                // Every applicable finding is ignored, so the rule has no score and lost none.
                lines.append("  \(summary.ruleID)  \(summary.name): ignored × weight \(number(weight)), lost 0.00")
            } else if summary.status == .deferred, let score = summary.score, let share {
                // Deferred in part: the rule counts at its weight times the share not deferred.
                let kept = weight * (1 - share)
                lines.append(
                    "  \(summary.ruleID)  \(summary.name): score \(String(format: "%.2f", score)), deferred "
                        + "\(percent(share)) × weight \(number(weight)), lost "
                        + String(format: "%.2f", kept * (1 - score)))
            } else {
                let score = summary.score.map { String(format: "%.2f", $0) } ?? "n/a"
                lines.append(
                    "  \(summary.ruleID)  \(summary.name): score \(score) × weight \(number(weight)), lost "
                        + String(format: "%.2f", lost))
            }
            let findings = report.findings.filter {
                $0.ruleID == summary.ruleID && (listsIgnored || $0.status != .ignored)
            }
            let shown = verbose ? findings : findings.filter { ($0.score ?? 1) < 0.99995 }
            for finding in shown {
                let score = finding.score.map { " (\(String(format: "%.2f", $0)))" } ?? ""
                lines.append("    \(word(finding.status))\(score) \(subject(finding, units))")
                lines += finding.measurements.map { "        \(describe($0, units))" }
            }
        }
        if units == .feetAndInches { lines += ignoredBlock(report, layout: layout, timeZone: timeZone) }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The "Ignored:" block after a blank line, one entry per record of `report.ignores` in its order; empty with none.
    /// A finding still ignored gives what it is about, its value now, the day it was ignored and, on a line of its own,
    /// the owner's note; one that got worse gives how.
    private static func ignoredBlock(_ report: RuleReport, layout: Layout, timeZone: TimeZone) -> [String] {
        guard let ignores = report.ignores, !ignores.isEmpty else { return [] }
        let identities = report.findingIdentities
        var lines = ["", "Ignored:"]
        for record in ignores {
            let identity = record.identity
            let stored = layout.ignoredFindings?.first { $0.identity == identity }
            let finding = identities.firstIndex(of: identity).map { report.findings[$0] }
            // The finding read as an ignore made now would read it: its hit set and the value under the ignore's key.
            let now = finding.flatMap { finding in
                stored.flatMap { IgnoredFinding(finding, identity: identity, note: nil, at: $0.ignoredAt) }
            }
            let subject = identity.subjectText ?? "the layout"
            let hits = (now?.acceptedItemIDs ?? []) + (now?.acceptedOpeningIDs ?? [])
            let about =
                "\(identity.ruleID) (\(RuleCatalog.displayName(of: identity.ruleID))): \(subject)"
                + (hits.isEmpty ? "" : " · \(hits.joined(separator: ", "))")
            if record.outcome == .worse {
                lines.append("  Worse than when ignored: \(about)" + (record.reason.map { " — \($0)" } ?? ""))
                continue
            }
            var details: [String] = []
            if let now, let value = now.value,
                let measurement = finding?.measurements.first(where: { $0.key == identity.key && $0.value == value })
            {
                let shown =
                    measurement.unit == .meters ? Length.feetAndInches(value) : self.value(value, measurement.unit)
                details.append("\(shown) \(measurement.name)")
            }
            if let stored { details.append("ignored \(day(stored.ignoredAt, in: timeZone))") }
            lines.append("  \(about)" + (details.isEmpty ? "" : " — \(details.joined(separator: ", "))"))
            if let note = stored?.note?.split(whereSeparator: \.isNewline).joined(separator: " ") {
                lines.append("      \"\(note)\"")
            }
        }
        return lines
    }

    /// The calendar day of `date` in `timeZone`, `2026-12-21`.
    private static func day(_ date: Date, in timeZone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    /// The studio's `StyleFitText.deferralLine` writes the same text; keep the two alike.
    /// `DEFERRED balance → symmetry`, with the items the finding names, what it scored and, for a graded deferral, the
    /// share deferred (`balance deferred 40%`).
    static func deferralLine(_ deferral: RuleDeferral) -> String {
        var line = "DEFERRED \(deferral.ruleID) → \(deferral.dimension.rawValue)"
        if !deferral.itemIDs.isEmpty { line += " (\(deferral.itemIDs.joined(separator: ", ")))" }
        if let score = deferral.score { line += ", scored \(String(format: "%.2f", score))" }
        if let share = deferral.share { line += ", \(deferral.ruleID) deferred \(percent(share))" }
        return line
    }

    /// "The owner accepted: <rule name> on <IDs>" for each ignored finding, for a model, which is never shown the
    /// owner's note (decision 1410).
    static func acceptedLines(_ report: RuleReport) -> [String] {
        CandidateComparison.acceptedLines(report)
    }

    /// A share as a whole percentage, `40%`.
    static func percent(_ share: Double) -> String {
        "\(Int((share * 100).rounded()))%"
    }

    /// `name: value; ideal …; acceptable …`, lengths in feet and inches with meters in parentheses.
    /// What a finding's line says after its status: its message for a person; for a model, the items, openings and
    /// features it names, or "the layout".
    static func subject(_ finding: RuleFinding, _ units: Units) -> String {
        guard units == .meters else { return finding.message }
        let named = finding.itemIDs + finding.openingIDs + finding.featureIDs
        return named.isEmpty ? "the layout" : "on " + named.map(QuotedName.id).joined(separator: ", ")
    }

    static func describe(_ measurement: RuleMeasurement, _ units: Units = .feetAndInches) -> String {
        // A measurement's name may hold an item's or opening's ID.
        let name = units == .meters ? QuotedName.line(measurement.name) : measurement.name
        var parts = ["\(name): \(value(measurement.value, measurement.unit, units))"]
        if let ideal = measurement.ideal {
            parts.append("ideal \(range(ideal, measurement.unit, units))")
        }
        if let knee = measurement.knee {
            parts.append("\(number(knee.score)) at \(value(knee.value, measurement.unit, units))")
        }
        if let acceptable = measurement.acceptable {
            parts.append("acceptable \(range(acceptable, measurement.unit, units))")
        }
        return parts.joined(separator: "; ")
    }

    static func value(_ value: Double, _ unit: RuleMeasurement.Unit, _ units: Units = .feetAndInches) -> String {
        switch unit {
        case .meters where units == .meters: "\(String(format: "%.2f", value)) m"
        case .meters: "\(Length.feetAndInches(value)) (\(String(format: "%.2f", value)) m)"
        case .degrees: "\(number(value))°"
        case .ratio: String(format: "%.2f", value)
        }
    }

    static func range(
        _ range: ClosedRange<Double>, _ unit: RuleMeasurement.Unit, _ units: Units = .feetAndInches
    ) -> String {
        let low = range.lowerBound.isFinite ? range.lowerBound : nil
        let high = range.upperBound.isFinite ? range.upperBound : nil
        switch (low, high) {
        case (let low?, let high?):
            if unit == .meters, units == .meters {
                return "\(String(format: "%.2f", low)) to \(String(format: "%.2f", high)) m"
            }
            if unit == .meters {
                return "\(Length.feetAndInches(low)) to \(Length.feetAndInches(high)) "
                    + "(\(String(format: "%.2f", low)) to \(String(format: "%.2f", high)) m)"
            }
            return "\(value(low, unit, units)) to \(value(high, unit, units))"
        case (let low?, nil): return "at least \(value(low, unit, units))"
        case (nil, let high?): return "at most \(value(high, unit, units))"
        case (nil, nil): return "any"
        }
    }

    static func word(_ status: RuleFinding.Status) -> String {
        switch status {
        case .pass: "pass"
        case .fail: "FAIL"
        case .notApplicable: "n/a"
        case .deferred: "deferred"
        case .ignored: "ignored"
        }
    }

    /// Up to two decimals, without trailing zeros.
    /// The studio's `StyleFitText.number` writes numbers the same way; keep the two alike.
    public static func number(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
