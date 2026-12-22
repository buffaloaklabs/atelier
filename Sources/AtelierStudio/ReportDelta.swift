import AtelierCore
import Foundation

/// How a layout's rule report changed with an edit: the score and validity before and after, and every finding paired
/// across the two reports and sorted by what changed, new hard failures first, for the inspector.
///
/// A finding is the same finding in both reports when its rule, closet, item IDs, opening IDs and feature IDs are equal,
/// the identity repair uses with the closet added (`ARCHITECTURE.md`, "What a repair may cost a soft rule"); findings
/// with the same identity pair up in report order. A finding present on one side only counts as passing (or absent) on the other.
///
/// Ignoring a failing finding is not a fix and restoring one is not a new failure, so both are `unchanged`, as is a
/// finding ignored in both reports, whatever its score did. Restoring moves nothing, so an ignored finding that fails
/// again is restored only when its identity (`RuleReport.findingIdentities`) is the same and the later report does not
/// hold its ignore as `worse`; one an edit brought back, worse or under another telling key, is a new failure (decision
/// 1412).
///
/// Both reports must have run the soft rules: a `.hardOnly` or `.firstHardFailure` report has a soft score of 0 that is
/// not a score, so the caller does not build a delta from it, and `init` stops on one (`precondition`).
public struct ReportDelta: Sendable, Equatable {
    /// What happened to one finding, in the order the inspector lists them.
    public enum Change: Int, Sendable, Comparable {
        /// A hard finding failing after and not before.
        case newHardFailure
        /// A soft finding failing after and not before.
        case newSoftFailure
        /// A soft finding whose score fell by more than `ReportDelta.scoreTolerance`.
        case worse
        /// A soft finding whose score rose by more than `ReportDelta.scoreTolerance`.
        case better
        /// A finding failing before and not after.
        case fixed
        case unchanged

        public static func < (lhs: Change, rhs: Change) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    public struct FindingChange: Sendable, Equatable {
        public var change: Change
        /// The finding before the edit; `nil` when only the later report has it.
        public var before: RuleFinding?
        /// The finding after the edit; `nil` when only the earlier report has it.
        public var after: RuleFinding?
        /// `after`'s identity in the later report, which tells two equal findings apart; `nil` when it has none.
        public var identity: FindingIdentity?

        public init(change: Change, before: RuleFinding?, after: RuleFinding?, identity: FindingIdentity? = nil) {
            self.change = change
            self.before = before
            self.after = after
            self.identity = identity
        }

        /// How far the soft score moved; 0 unless both sides have a score.
        var scoreChange: Double {
            guard let first = before?.score, let second = after?.score else { return 0 }
            return abs(second - first)
        }
    }

    /// A soft score change no larger than this is `unchanged`: reports round scores, so smaller moves are noise.
    public static let scoreTolerance = 0.005

    /// `softScoreWithoutDeferrals ?? softScore` of the earlier report, so layouts under different profiles compare on
    /// one scale.
    public var scoreBefore: Double
    public var scoreAfter: Double
    public var validBefore: Bool
    public var validAfter: Bool
    /// Sorted by `change`, then by the size of the score change, largest first, then catalog order.
    public var findings: [FindingChange]

    public init(before: RuleReport, after: RuleReport) {
        precondition(
            ReportDelta.ranSoftRules(before) && ReportDelta.ranSoftRules(after),
            "A report delta needs reports that ran the soft rules")
        scoreBefore = before.softScoreWithoutDeferrals ?? before.softScore
        scoreAfter = after.softScoreWithoutDeferrals ?? after.softScore
        validBefore = before.isValid
        validAfter = after.isValid

        var ruleOrder: [RuleID: Int] = [:]
        for summary in after.summaries + before.summaries where ruleOrder[summary.ruleID] == nil {
            ruleOrder[summary.ruleID] = ruleOrder.count
        }

        // Earlier findings waiting for a partner, by identity, in report order.
        var waiting: [Identity: [(index: Int, finding: RuleFinding)]] = [:]
        for (index, finding) in before.findings.enumerated() {
            waiting[Identity(finding), default: []].append((index, finding))
        }
        let earlierIdentities = before.findingIdentities
        let laterIdentities = after.findingIdentities
        let worsened = Set((after.ignores ?? []).filter { $0.outcome == .worse }.map(\.identity))
        var paired: [(change: FindingChange, rule: Int, index: Int)] = []
        for (index, finding) in after.findings.enumerated() {
            let identity = Identity(finding)
            var earlier: RuleFinding?
            var isSameSituation = false
            if var queue = waiting[identity], !queue.isEmpty {
                let partner = queue.removeFirst()
                earlier = partner.finding
                waiting[identity] = queue
                let later = laterIdentities[index]
                isSameSituation = earlierIdentities[partner.index] == later && !(later.map(worsened.contains) ?? false)
            }
            let change = FindingChange(
                change: ReportDelta.change(
                    before: earlier, after: finding, isSameSituation: isSameSituation),
                before: earlier, after: finding, identity: laterIdentities[index])
            paired.append((change, ruleOrder[finding.ruleID] ?? Int.max, index))
        }
        for (identity, queue) in waiting {
            for (index, finding) in queue {
                let change = FindingChange(
                    change: ReportDelta.change(before: finding, after: nil, isSameSituation: false), before: finding,
                    after: nil)
                paired.append((change, ruleOrder[identity.ruleID] ?? Int.max, index))
            }
        }
        findings = paired.sorted { first, second in
            if first.change.change != second.change.change { return first.change.change < second.change.change }
            if first.change.scoreChange != second.change.scoreChange {
                return first.change.scoreChange > second.change.scoreChange
            }
            if first.rule != second.rule { return first.rule < second.rule }
            // Within a rule, an earlier finding's own report order; one present before only goes after those present
            // after, at the same index.
            if first.index != second.index { return first.index < second.index }
            return first.change.after != nil && second.change.after == nil
        }.map(\.change)
    }

    /// Findings whose change is not `unchanged`.
    public var changed: [FindingChange] {
        findings.filter { $0.change != .unchanged }
    }

    /// `isSameSituation` says the finding's identity is the same in both reports and its ignore is not `worse`, so an
    /// ignored finding failing again was restored rather than brought back by an edit.
    private static func change(before: RuleFinding?, after: RuleFinding?, isSameSituation: Bool) -> Change {
        let failedBefore = before?.status == .fail
        let failsAfter = after?.status == .fail
        let ignoredBefore = before?.status == .ignored
        if after?.status == .ignored && (failedBefore || ignoredBefore) { return .unchanged }
        if failsAfter && ignoredBefore && isSameSituation { return .unchanged }
        let isHard = (after ?? before)?.severity == .hard
        if failsAfter && !failedBefore { return isHard ? .newHardFailure : .newSoftFailure }
        if failedBefore && !failsAfter { return .fixed }
        guard !isHard, let first = before?.score, let second = after?.score else { return .unchanged }
        if second < first - scoreTolerance { return .worse }
        if second > first + scoreTolerance { return .better }
        return .unchanged
    }

    private static func ranSoftRules(_ report: RuleReport) -> Bool {
        report.summaries.contains { $0.severity != .hard }
    }

    /// What makes two findings the same finding.
    private struct Identity: Hashable {
        var ruleID: RuleID
        var closetID: String?
        var itemIDs: [String]
        var openingIDs: [String]
        var featureIDs: [String]

        init(_ finding: RuleFinding) {
            ruleID = finding.ruleID
            closetID = finding.closetID
            itemIDs = finding.itemIDs
            openingIDs = finding.openingIDs
            featureIDs = finding.featureIDs
        }
    }
}
