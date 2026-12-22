import AtelierCore
import Foundation

/// A report's findings by kind, as the score ring draws them (decision 412): passing (`pass` or `deferred`), soft
/// (`fail`, soft severity) and hard (`fail`, hard severity); `notApplicable` is left out. A soft finding fails only at a
/// score of 0, so the soft count is the findings that scored 0. Findings the owner ignored are counted apart and are no
/// part of the ring (decision 1412).
public struct FindingCounts: Sendable, Equatable {
    public var passing: Int
    public var soft: Int
    public var hard: Int
    /// The findings with status `ignored`; not part of `total`.
    public var ignored: Int

    public var total: Int { passing + soft + hard }

    public init(passing: Int, soft: Int, hard: Int, ignored: Int = 0) {
        self.passing = passing
        self.soft = soft
        self.hard = hard
        self.ignored = ignored
    }

    public init(report: RuleReport) {
        var counts = FindingCounts(passing: 0, soft: 0, hard: 0)
        for finding in report.findings {
            switch finding.status {
            case .pass, .deferred: counts.passing += 1
            case .fail:
                if finding.severity == .hard { counts.hard += 1 } else { counts.soft += 1 }
            case .ignored: counts.ignored += 1
            case .notApplicable: break
            }
        }
        self = counts
    }
}
