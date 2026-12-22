import AtelierCore
import Foundation

/// The studio's words for ignored findings (decision 1412). `atelier check`'s Ignored block (`ReportFormatter`) names a
/// finding's subject, value and hit set in the same order; keep the two alike.
public enum IgnoredFindingText {
    public static let popoverBody =
        "It stays listed under Ignored and stops counting against this layout. It comes back if it gets worse."
    public static let notePlaceholder = "Why (optional), such as “we never use this door”"
    public static let canvasTag = "ignored"

    /// The Ignored group's title, "Ignored (2)".
    public static func groupTitle(count: Int) -> String {
        "Ignored (\(count))"
    }

    /// What was ignored: the subject's IDs, then what stood in the way when it was ignored, "door-1 · armchair-1";
    /// "Whole layout" in place of a subject with no IDs.
    public static func subject(_ ignore: IgnoredFinding) -> String {
        let subject = ignore.identity.subjectIDs
        let accepted = ignore.acceptedItemIDs + ignore.acceptedOpeningIDs
        let name = subject.isEmpty ? "Whole layout" : subject.joined(separator: ", ")
        return accepted.isEmpty ? name : "\(name) · \(accepted.joined(separator: ", "))"
    }

    /// The value the finding has now and the day it was ignored, in `timeZone`: "0′ 5½″ reach into the swing · ignored
    /// Dec 21"; the day alone with no value, and "Not happening now" when dormant. How a `worse` one got worse is in
    /// its `state`, not here.
    public static func detail(_ row: IgnoredFindingRow, timeZone: TimeZone = .current) -> String {
        if row.state == .dormant { return "Not happening now" }
        let day = SuggestionText.dayWords(row.ignore.ignoredAt, timeZone: timeZone)
        guard let measurement = measurement(of: row) else { return "Ignored \(day)" }
        return "\(FindingText.value(measurement)) \(measurement.name) · ignored \(day)"
    }

    /// The score card's line, "2 ignored"; `nil` at 0.
    public static func ringLine(count: Int) -> String? {
        count > 0 ? "\(count) ignored" : nil
    }

    /// The popover's question, "Ignore Door swing clear for door-1?", naming the finding's subject and not what is in
    /// the way.
    public static func popoverTitle(_ finding: RuleFinding) -> String {
        let subject = FindingIdentity(subjectOf: finding)?.subjectIDs ?? []
        let name = subject.isEmpty ? "the whole layout" : subject.joined(separator: ", ")
        return "Ignore \(RuleCatalog.displayName(of: finding.ruleID)) for \(name)?"
    }

    /// Whether to offer Ignore… on `finding`: it can be ignored (`RuleFinding.canBeIgnored`) and is not already.
    public static func canIgnore(_ finding: RuleFinding) -> Bool {
        finding.status != .ignored && finding.canBeIgnored
    }

    /// The measurement an ignore made now would hold the finding to: under the ignore's key, the one furthest outside
    /// its range among several.
    private static func measurement(of row: IgnoredFindingRow) -> RuleMeasurement? {
        guard let finding = row.finding,
            let now = IgnoredFinding(finding, identity: row.id, note: nil, at: row.ignore.ignoredAt),
            let value = now.value
        else { return nil }
        return finding.measurements.first { $0.key == row.id.key && $0.value == value }
    }
}
