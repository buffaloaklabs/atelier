import Foundation

/// The table a critic reads to compare candidate layouts: one line per candidate, every number in it Core's own, so
/// the critic never has to measure.
///
/// After a header, each line gives, separated by two spaces: the candidate's ID, in full, since the critic answers with
/// it; its profile's title, or `none`; `valid` or `INVALID`; the soft score and the soft score without deferrals (the
/// plain score, the same as the soft score with no profile), to two decimals; the fit's share of targets met as a whole
/// percentage, or `-` with nothing targeted; the three soft rules with the lowest scores, each with its score (ties in
/// catalog order); the rules with a deferred finding, or `-`; and the item count. A line is at most
/// `maximumLineLength` characters whenever its ID is at most `maximumIDLength`: when a line would be longer, the title
/// is cut with `…` first, down to `minimumNameLength`, then the rule IDs among the lowest scores, then the deferred
/// rules' IDs. The ID is never cut, so a longer ID makes a longer line.
///
/// A finding the owner ignored is out of its candidate's `valid`, `soft` and `plain`. When any candidate has one, a blank
/// line and then one line per ignored finding follow the rows, naming the candidate, the rule and what the finding is
/// about, with no number, date or note (decision 1410).
public enum CandidateComparison {
    /// One candidate's line: what Core measured on it.
    public struct Row: Sendable {
        public var id: String
        /// The title of the profile the candidate was made under; `nil` with none.
        public var profileTitle: String?
        /// The candidate's full report, under its profile.
        public var report: RuleReport
        /// Its fit to its profile (`ProfileFit.measure`).
        public var fit: ProfileFit
        public var itemCount: Int

        public init(id: String, profileTitle: String?, report: RuleReport, fit: ProfileFit, itemCount: Int) {
            self.id = id
            self.profileTitle = profileTitle
            self.report = report
            self.fit = fit
            self.itemCount = itemCount
        }
    }

    /// The longest a line of the table may be.
    public static let maximumLineLength = 160
    /// The longest ID whose line is sure to fit `maximumLineLength`.
    public static let maximumIDLength = 60
    /// The fewest characters a title or rule ID is cut to.
    public static let minimumNameLength = 4
    /// How many of the lowest-scoring soft rules a line names.
    public static let lowestRuleCount = 3

    /// The column names, in order.
    public static let header = "candidate  profile  valid  soft  plain  fit  lowest soft rules  deferred  items"

    /// The header, then one line per row in the order given, then, when any row has one, a blank line and each row's
    /// `acceptedLines`, each line ending in a newline.
    public static func table(_ rows: [Row]) -> String {
        let accepted = rows.flatMap(acceptedLines)
        return ([header] + rows.map(line) + (accepted.isEmpty ? [] : [""] + accepted)).map { $0 + "\n" }.joined()
    }

    /// The row's `acceptedLines(_:)` of its report, each after its ID: "a: The owner accepted: Door swing clear on
    /// door-1".
    static func acceptedLines(_ row: Row) -> [String] {
        acceptedLines(row.report).map { "\(row.id): \($0)" }
    }

    /// "The owner accepted: <rule name> on <subject IDs>", or "… for the layout" with no subject, for each finding the
    /// report leaves out as ignored, in its order: what a model is told of them. A finding that got worse is judged as
    /// written and has no line, and neither has a closet's, since a model does not see closets (decision 1317).
    public static func acceptedLines(_ report: RuleReport) -> [String] {
        (report.ignores ?? []).filter { $0.outcome == .ignored && $0.identity.closetID == nil }.map { ignore in
            let subject = ignore.identity.subjectIDs
            return "The owner accepted: \(RuleCatalog.displayName(of: ignore.identity.ruleID)) "
                + (subject.isEmpty ? "for the layout" : "on \(subject.map(QuotedName.id).joined(separator: ", "))")
        }
    }

    /// One row's line.
    static func line(_ row: Row) -> String {
        let lowest = lowestSoftRules(row.report)
        let profile = row.profileTitle ?? "none"
        let deferredIDs = deferredRules(row.report)
        func build(title titleLength: Int, rules ruleLength: Int, deferred deferredLength: Int) -> String {
            let rules = lowest.map { "\(cut($0.ruleID.rawValue, to: ruleLength)) \(score($0.score ?? 0))" }
            let deferred = deferredIDs.map { cut($0, to: deferredLength) }
            return [
                row.id,
                cut(profile, to: titleLength),
                row.report.isValid ? "valid" : "INVALID",
                score(row.report.softScore),
                score(row.report.softScoreWithoutDeferrals ?? row.report.softScore),
                row.fit.share.map { "\(Int(($0 * 100).rounded()))%" } ?? "-",
                rules.isEmpty ? "-" : rules.joined(separator: ", "),
                deferred.isEmpty ? "-" : deferred.joined(separator: ", "),
                String(row.itemCount),
            ].joined(separator: "  ")
        }
        let longestRule = lowest.map(\.ruleID.rawValue.count).max() ?? minimumNameLength
        let longestDeferred = deferredIDs.map(\.count).max() ?? minimumNameLength
        var title = max(profile.count, minimumNameLength)
        var rules = max(longestRule, minimumNameLength)
        var deferred = max(longestDeferred, minimumNameLength)
        var line = build(title: title, rules: rules, deferred: deferred)
        // Cut the title, then the rule IDs, then the deferred rules' IDs, one character at a time, until the line fits.
        while line.count > maximumLineLength {
            if title > minimumNameLength {
                title -= 1
            } else if rules > minimumNameLength {
                rules -= 1
            } else if deferred > minimumNameLength {
                deferred -= 1
            } else {
                break
            }
            line = build(title: title, rules: rules, deferred: deferred)
        }
        return line
    }

    /// The soft rules with a score, lowest first, ties in catalog order, at most `lowestRuleCount` of them.
    static func lowestSoftRules(_ report: RuleReport) -> [RuleSummary] {
        let scored = report.summaries.enumerated().filter { $0.element.severity != .hard && $0.element.score != nil }
        return scored.sorted { first, second in
            let (a, b) = (first.element.score ?? 0, second.element.score ?? 0)
            return a != b ? a < b : first.offset < second.offset
        }.prefix(lowestRuleCount).map(\.element)
    }

    /// The rules with a deferred finding, in the order of the report's deferrals, each once.
    private static func deferredRules(_ report: RuleReport) -> [String] {
        var names: [String] = []
        for deferral in report.deferrals ?? [] where !names.contains(deferral.ruleID.rawValue) {
            names.append(deferral.ruleID.rawValue)
        }
        return names
    }

    private static func score(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    /// `text` with at most `length` characters, ending in `…` when cut.
    private static func cut(_ text: String, to length: Int) -> String {
        text.count <= length ? text : String(text.prefix(length - 1)) + "…"
    }
}
