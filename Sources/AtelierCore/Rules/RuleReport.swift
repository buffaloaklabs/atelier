import Foundation

/// One rule's findings summed up.
public struct RuleSummary: Codable, Sendable, Equatable {
    public var ruleID: RuleID
    public var name: String
    public var severity: Severity
    /// `fail` when any finding fails, else `pass` when any passes, else `deferred` when any finding is deferred (every
    /// applicable finding is), else `notApplicable`.
    public var status: RuleFinding.Status
    /// For a soft rule with an applicable finding that is not deferred, `RuleReport.ruleScore` of those findings; for
    /// one whose findings are deferred in part (`RuleDeferral.share` under 1), `ruleScore` of them all; otherwise
    /// `nil`.
    public var score: Double?
    public var findingCount: Int
    public var failureCount: Int

    public init(
        ruleID: RuleID,
        name: String,
        severity: Severity,
        status: RuleFinding.Status,
        score: Double?,
        findingCount: Int,
        failureCount: Int
    ) {
        self.ruleID = ruleID
        self.name = name
        self.severity = severity
        self.status = status
        self.score = score.map(roundedForReport)
        self.findingCount = findingCount
        self.failureCount = failureCount
    }
}

/// Every rule's findings on one layout, and what they add up to.
public struct RuleReport: Codable, Sendable, Equatable {
    /// All findings, rule by rule in catalog order.
    public var findings: [RuleFinding]
    /// Whether no hard rule failed.
    public var isValid: Bool
    public var hardFailureCount: Int
    /// The weighted mean of the soft rules' scores over the rules with at least one applicable finding that is not
    /// deferred, each rule contributing `ruleScore` of those findings (0.75 × worst + 0.25 × mean); 1 when no soft rule
    /// applies.
    /// In `.hardOnly` and `.firstHardFailure` no soft rule runs and it is 0, which is not a score: a report that sorts by
    /// it must first check that the soft rules ran.
    public var softScore: Double
    /// One summary per rule run, in catalog order. In `.firstHardFailure` the failing rule's summary counts only the
    /// findings kept, up to its first failure.
    public var summaries: [RuleSummary]
    /// The ID of the design profile the layout was evaluated under; `nil`, and absent from the encoding, with none.
    public var profileID: String?
    /// One per deferred finding, in the order of `findings`; `nil` with no profile, and empty under a profile that
    /// defers nothing or in a mode that runs no soft rule.
    public var deferrals: [RuleDeferral]?
    /// Under a profile, the soft score the same findings give with no profile, every deferred finding counted as it
    /// scored, so layouts made under different profiles can be set side by side on one scale; `nil` with no profile.
    /// In `.hardOnly` and `.firstHardFailure` it is 0, as `softScore` is.
    public var softScoreWithoutDeferrals: Double?

    public init(
        findings: [RuleFinding], isValid: Bool, hardFailureCount: Int, softScore: Double, summaries: [RuleSummary],
        profileID: String? = nil, deferrals: [RuleDeferral]? = nil, softScoreWithoutDeferrals: Double? = nil
    ) {
        self.findings = findings
        self.isValid = isValid
        self.hardFailureCount = hardFailureCount
        self.softScore = softScore
        self.summaries = summaries
        self.profileID = profileID
        self.deferrals = deferrals
        self.softScoreWithoutDeferrals = softScoreWithoutDeferrals
    }

    /// A soft rule's score from its applicable findings' scores (spec section 6): `0.75 × worst + 0.25 × mean`, so one
    /// serious offender is not averaged away and fixing the others still counts. A single finding scores its own
    /// score; no findings, `nil`.
    public static func ruleScore(_ scores: [Double]) -> Double? {
        guard let worst = scores.min() else { return nil }
        let mean = scores.reduce(0, +) / Double(scores.count)
        return worstFindingWeight * worst + (1 - worstFindingWeight) * mean
    }

    /// The share of a soft rule's score that comes from its worst finding, 0.75; the mean of its findings carries the
    /// rest. Prompts quote it from here.
    public static let worstFindingWeight = 0.75

    /// The report for `rules`, where `findings[i]` holds what `rules[i]` found. Without `scoresSoftRules` (an
    /// evaluation of the hard rules alone) the soft score is 0. With `profile`, the report names it and carries
    /// `deferrals` and `softScoreWithoutDeferrals`: a deferred finding leaves its rule's score as a not-applicable one
    /// does, and a rule whose every applicable finding is deferred leaves the weighted mean. A rule whose findings are
    /// all deferred with a `share` under 1 (graded, as `balance` is by `symmetry`) stays in the mean at its weight
    /// times the share not deferred, so its weight runs linearly from in full at a share of 0 to out at 1. With none,
    /// the report is what it was before profiles existed, byte for byte.
    init(
        rules: [any DesignRule], findings: [[RuleFinding]], scoresSoftRules: Bool = true,
        profile: DesignProfile? = nil, deferrals: [RuleDeferral] = []
    ) {
        var summaries: [RuleSummary] = []
        var weighted = 0.0
        var totalWeight = 0.0
        var weightedWithout = 0.0
        var totalWeightWithout = 0.0
        // The share deferred of each rule deferred in part.
        var partShares: [RuleID: Double] = [:]
        for deferral in deferrals {
            if let share = deferral.share, share < 1 { partShares[deferral.ruleID] = share }
        }
        for (rule, ruleFindings) in zip(rules, findings) {
            let applicable = ruleFindings.filter { $0.status != .notApplicable }
            let scored = applicable.filter { $0.status != .deferred }
            let failures = ruleFindings.filter { $0.status == .fail }.count
            let status: RuleFinding.Status =
                failures > 0
                ? .fail : !scored.isEmpty ? .pass : applicable.isEmpty ? .notApplicable : .deferred
            var score: Double?
            if let weight = rule.severity.weight {
                if let combined = RuleReport.ruleScore(scored.compactMap(\.score)) {
                    score = combined
                    weighted += weight * combined
                    totalWeight += weight
                } else if let share = partShares[rule.id],
                    let combined = RuleReport.ruleScore(applicable.compactMap(\.score))
                {
                    score = combined
                    weighted += weight * (1 - share) * combined
                    totalWeight += weight * (1 - share)
                }
                if let combined = RuleReport.ruleScore(applicable.compactMap(\.score)) {
                    weightedWithout += weight * combined
                    totalWeightWithout += weight
                }
            }
            summaries.append(
                RuleSummary(
                    ruleID: rule.id, name: rule.name, severity: rule.severity, status: status, score: score,
                    findingCount: ruleFindings.count, failureCount: failures))
        }
        let all = findings.flatMap { $0 }
        let hardFailures = all.filter { $0.severity == .hard && $0.status == .fail }.count
        func mean(_ weighted: Double, _ total: Double) -> Double {
            scoresSoftRules ? roundedForReport(total > 0 ? weighted / total : 1) : 0
        }
        self.init(
            findings: all, isValid: hardFailures == 0, hardFailureCount: hardFailures,
            softScore: mean(weighted, totalWeight), summaries: summaries, profileID: profile?.id,
            deferrals: profile.map { _ in deferrals },
            softScoreWithoutDeferrals: profile.map { _ in mean(weightedWithout, totalWeightWithout) })
    }
}
