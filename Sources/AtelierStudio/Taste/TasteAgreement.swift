import AtelierCore
import Foundation

/// How far the soft score, and each soft rule, puts the owner's rated layouts in the order their stars do (decision
/// 1249). It is a measurement only: no rule, threshold or weight is set from it.
public struct TasteAgreement: Codable, Sendable, Equatable {
    public struct RuleLine: Codable, Sendable, Equatable {
        public var ruleID: String
        public var rho: Double
        /// How many rated layouts the rule judges.
        public var count: Int

        public init(ruleID: String, rho: Double, count: Int) {
            self.ruleID = ruleID
            self.rho = rho
            self.count = count
        }
    }

    /// The rated layouts, each once by its digest.
    public var count: Int
    /// How many of them this build scored again; the others have the scores of the build that logged them.
    public var recomputed: Int
    /// The rank correlation of the soft score, with no profile, and the stars; `nil` with fewer than
    /// `RankCorrelation.minimumPairs` layouts, or when all have the same stars or the same score.
    public var rho: Double?
    public var interval: RankCorrelation.Interval?
    /// The rules that judge at least `RankCorrelation.minimumPairs` rated layouts, lowest correlation first, two equal
    /// ones by ID.
    public var rules: [RuleLine]
    /// How many rules judge as many but have no correlation, since they score every layout the same or the layouts they
    /// judge all have the same stars.
    public var rulesWithoutCorrelation: Int

    public init(
        count: Int, recomputed: Int, rho: Double?, interval: RankCorrelation.Interval?, rules: [RuleLine],
        rulesWithoutCorrelation: Int
    ) {
        self.count = count
        self.recomputed = recomputed
        self.rho = rho
        self.interval = interval
        self.rules = rules
        self.rulesWithoutCorrelation = rulesWithoutCorrelation
    }

    /// The agreement over each layout's latest rating with stars. Its scores are those `recompute` gives for the event
    /// when the layout still exists, else the event's own. A snapshot with another digest is of another layout and is not
    /// used.
    public static func measure(
        events: [TasteEvent], recompute: (TasteEvent) -> TasteSnapshot?
    ) -> TasteAgreement {
        var recomputed = 0
        var plain: (scores: [Double], stars: [Double]) = ([], [])
        var byRule: [String: (scores: [Double], stars: [Double])] = [:]
        for layout in TasteEvidence.ratedLayouts(from: events) {
            var snapshot = layout.snapshot
            if let fresh = recompute(layout.event), fresh.digest == snapshot.digest {
                snapshot = fresh
                recomputed += 1
            }
            let stars = Double(layout.stars)
            plain.scores.append(snapshot.plainScore)
            plain.stars.append(stars)
            for (rule, score) in snapshot.ruleScores {
                byRule[rule, default: ([], [])].scores.append(score)
                byRule[rule, default: ([], [])].stars.append(stars)
            }
        }
        let judging = byRule.filter { $0.value.scores.count >= RankCorrelation.minimumPairs }
        let rules = judging.compactMap { rule, pairs in
            RankCorrelation.spearman(pairs.scores, pairs.stars).map {
                RuleLine(ruleID: rule, rho: $0, count: pairs.scores.count)
            }
        }
        return TasteAgreement(
            count: plain.scores.count, recomputed: recomputed,
            rho: RankCorrelation.spearman(plain.scores, plain.stars),
            interval: RankCorrelation.bootstrap(plain.scores, plain.stars),
            rules: rules.sorted { ($0.rho, $0.ruleID) < ($1.rho, $1.ruleID) },
            rulesWithoutCorrelation: judging.count - rules.count)
    }
}
