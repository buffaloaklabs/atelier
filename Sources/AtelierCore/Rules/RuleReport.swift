import Foundation

/// One rule's findings summed up.
public struct RuleSummary: Codable, Sendable, Equatable {
    public var ruleID: RuleID
    public var name: String
    public var severity: Severity
    /// `fail` when any finding fails, else `pass` when any passes, else `notApplicable`.
    public var status: RuleFinding.Status
    /// For a soft rule with an applicable finding, `RuleReport.ruleScore` of its applicable findings; otherwise `nil`.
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
    /// The weighted mean of the soft rules' scores over the rules with at least one applicable finding, each rule
    /// contributing `ruleScore` of its findings (0.75 × worst + 0.25 × mean); 1 when no soft rule applies.
    /// In `.hardOnly` and `.firstHardFailure` no soft rule runs and it is 0, which is not a score: a report that sorts by
    /// it must first check that the soft rules ran.
    public var softScore: Double
    /// One summary per rule run, in catalog order. In `.firstHardFailure` the failing rule's summary counts only the
    /// findings kept, up to its first failure.
    public var summaries: [RuleSummary]

    public init(
        findings: [RuleFinding], isValid: Bool, hardFailureCount: Int, softScore: Double, summaries: [RuleSummary]
    ) {
        self.findings = findings
        self.isValid = isValid
        self.hardFailureCount = hardFailureCount
        self.softScore = softScore
        self.summaries = summaries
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
    /// evaluation of the hard rules alone) the soft score is 0.
    init(rules: [any DesignRule], findings: [[RuleFinding]], scoresSoftRules: Bool = true) {
        var summaries: [RuleSummary] = []
        var weighted = 0.0
        var totalWeight = 0.0
        for (rule, ruleFindings) in zip(rules, findings) {
            let applicable = ruleFindings.filter { $0.status != .notApplicable }
            let failures = ruleFindings.filter { $0.status == .fail }.count
            let status: RuleFinding.Status =
                failures > 0 ? .fail : applicable.isEmpty ? .notApplicable : .pass
            var score: Double?
            if let weight = rule.severity.weight {
                if let combined = RuleReport.ruleScore(applicable.compactMap(\.score)) {
                    score = combined
                    weighted += weight * combined
                    totalWeight += weight
                }
            }
            summaries.append(
                RuleSummary(
                    ruleID: rule.id, name: rule.name, severity: rule.severity, status: status, score: score,
                    findingCount: ruleFindings.count, failureCount: failures))
        }
        let all = findings.flatMap { $0 }
        let hardFailures = all.filter { $0.severity == .hard && $0.status == .fail }.count
        self.init(
            findings: all, isValid: hardFailures == 0, hardFailureCount: hardFailures,
            softScore: scoresSoftRules ? roundedForReport(totalWeight > 0 ? weighted / totalWeight : 1) : 0,
            summaries: summaries)
    }
}
