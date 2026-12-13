import AtelierCore
import AtelierDesigner
import Foundation

/// A rate with its 95% Wilson interval (decision 787).
public struct Rate: Sendable, Equatable {
    public var successes: Int
    public var trials: Int

    public init(successes: Int, trials: Int) {
        self.successes = successes
        self.trials = trials
    }

    /// The share, or nil with no trials.
    public var value: Double? { trials > 0 ? Double(successes) / Double(trials) : nil }
    public var interval: ClosedRange<Double>? { BakeoffMetrics.wilson(successes: successes, trials: trials) }

    /// Pools rates: their successes and trials added.
    public static func pooled(_ rates: [Rate]) -> Rate {
        Rate(successes: rates.map(\.successes).reduce(0, +), trials: rates.map(\.trials).reduce(0, +))
    }
}

/// How fast a pass ran and how it was throttled (decision 787).
public struct Throughput: Sendable, Equatable {
    public var calls: Int
    public var judged: Int
    public var medianLatency: Double?
    public var p95Latency: Double?
    /// Calls started in each 15-minute window from the first, as calls per hour.
    public var callsPerHourByWindow: [Double]
    /// Judgments per hour from the first call's start to the last call's end.
    public var sustainedPerHour: Double?
    /// Failures per hundred calls, by kind.
    public var errorsPerHundred: [JudgeErrorKind: Double]
    /// Seconds from the first call to the first throttle.
    public var firstThrottleAfter: Double?
    /// Seconds from the first throttle to the next judgment.
    public var throttleLasted: Double?
    /// Whether a judgment followed the first throttle.
    public var recovered: Bool?

    /// Hours to judge `count` products at the sustained rate.
    public func projectedHours(for count: Int = 10_000) -> Double? {
        guard let sustainedPerHour, sustainedPerHour > 0 else { return nil }
        return Double(count) / sustainedPerHour
    }
}

/// The bake-off's metrics (decision 787): agreement with the owner's labels and ABO's, consistency, kind, taste and
/// attributes, each a `Rate` with its interval, and the throughput of the calls. Every input is a judgment or a label
/// keyed by item ID; nothing here reads a product's name.
public enum BakeoffMetrics {
    /// The 95% Wilson score interval of `successes` in `trials`; nil for no trials.
    public static func wilson(successes: Int, trials: Int, z: Double = 1.96) -> ClosedRange<Double>? {
        guard trials > 0 else { return nil }
        let n = Double(trials)
        let p = Double(successes) / n
        let z2 = z * z
        let center = (p + z2 / (2 * n)) / (1 + z2 / n)
        let half = z * ((p * (1 - p) / n + z2 / (4 * n * n)).squareRoot()) / (1 + z2 / n)
        return max(0, center - half)...min(1, center + half)
    }

    /// Cohen's kappa of two raters' choices, nil counted as the category "none"; nil with no pairs or when chance
    /// agreement is certain.
    public static func kappa(_ pairs: [(String?, String?)]) -> Double? {
        guard !pairs.isEmpty else { return nil }
        let n = Double(pairs.count)
        let none = "\u{0}none"
        let first = pairs.map { $0.0 ?? none }
        let second = pairs.map { $0.1 ?? none }
        let observed = Double(zip(first, second).filter { $0 == $1 }.count) / n
        var expected = 0.0
        for category in Set(first + second) {
            expected +=
                (Double(first.filter { $0 == category }.count) / n)
                * (Double(second.filter { $0 == category }.count) / n)
        }
        guard expected < 1 else { return nil }
        return (observed - expected) / (1 - expected)
    }

    /// The profiles a judgment ranks highest: those judged typical, else those judged compatible, else none.
    public static func bestFit(_ judgment: StyleJudgment, profileOrder: [String]) -> Set<String> {
        let typical = profileOrder.filter { judgment.verdicts[$0] == .typical }
        if !typical.isEmpty { return Set(typical) }
        return Set(profileOrder.filter { judgment.verdicts[$0] == .compatible })
    }

    /// One choice for kappa: the first of `bestFit` in profile order, or nil.
    public static func choice(_ judgment: StyleJudgment, profileOrder: [String]) -> String? {
        let best = bestFit(judgment, profileOrder: profileOrder)
        return profileOrder.first { best.contains($0) }
    }

    /// Of the labeled products with a best-fit set, the share whose set holds the owner's best fit, "None of these"
    /// matching an empty set. The owner's best fit is their first pick when it was made before the page revealed the
    /// judge's (`OwnerLabel.gradedPick`, decision 832), as in every comparison with the owner.
    public static func bestFitAgreement(sets: [String: Set<String>], labels: [String: OwnerLabel]) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for (itemID, label) in labels where label.hasStyleLabel {
            guard let set = sets[itemID] else { continue }
            rate.trials += 1
            let agrees = label.gradedPick.map { set.contains($0) } ?? set.isEmpty
            if agrees { rate.successes += 1 }
        }
        return rate
    }

    /// Of the labeled products called typical for `profile`, the share whose owner best fit is `profile`. No trials
    /// when nothing was called typical.
    public static func precisionOfTypical(
        profile: String, typical: [String: Set<String>], labels: [String: OwnerLabel]
    ) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for (itemID, label) in labels where label.hasStyleLabel && typical[itemID]?.contains(profile) == true {
            rate.trials += 1
            if label.gradedPick == profile { rate.successes += 1 }
        }
        return rate
    }

    /// The profiles a judgment calls typical.
    public static func typical(_ judgment: StyleJudgment) -> Set<String> {
        Set(judgment.verdicts.filter { $0.value == .typical }.keys)
    }

    /// ABO's label of a listing: the profile its first style the table maps names; nil when none maps.
    /// A style mapped to a profile `profileIDs` lacks counts as mapping to none (decision 830).
    public static func aboProfile(_ listing: BakeoffListing, among profileIDs: Set<String>) -> String? {
        listing.styles.lazy.compactMap { ABOStyleTable.profile(for: $0, among: profileIDs) }.first
    }

    /// Of the products whose ABO style maps, the share whose best-fit set holds ABO's profile.
    public static func aboAgreement(
        sets: [String: Set<String>], sample: BakeoffSample, profileIDs: Set<String>
    ) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for product in sample.products {
            guard let abo = aboProfile(product.listing, among: profileIDs), let set = sets[product.listing.itemID]
            else { continue }
            rate.trials += 1
            if set.contains(abo) { rate.successes += 1 }
        }
        return rate
    }

    /// ABO's own agreement with the owner: of the labeled products whose ABO style maps, the share the owner gave
    /// that profile.
    public static func aboOwnerAgreement(
        sample: BakeoffSample, labels: [String: OwnerLabel], profileIDs: Set<String>
    ) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for product in sample.products {
            guard let abo = aboProfile(product.listing, among: profileIDs), let label = labels[product.listing.itemID],
                label.hasStyleLabel
            else { continue }
            rate.trials += 1
            if label.gradedPick == abo { rate.successes += 1 }
        }
        return rate
    }

    /// Of the verdicts given in both passes, the share that changed.
    public static func consistency(first: [String: StyleJudgment], second: [String: StyleJudgment]) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for (itemID, judgment) in second {
            guard let earlier = first[itemID] else { continue }
            for (profile, verdict) in judgment.verdicts {
                guard let before = earlier.verdicts[profile] else { continue }
                rate.trials += 1
                if before != verdict { rate.successes += 1 }
            }
        }
        return rate
    }

    /// Of the judged products, the share whose proposed kind is the kind table's.
    public static func kindAccuracy(judgments: [String: StyleJudgment], sample: BakeoffSample) -> Rate {
        var rate = Rate(successes: 0, trials: 0)
        for product in sample.products {
            guard let judgment = judgments[product.listing.itemID] else { continue }
            rate.trials += 1
            if judgment.kind == product.kind { rate.successes += 1 }
        }
        return rate
    }

    /// Of the owner's "would consider" products with a score, the share in the top third by score. Products tied at the
    /// edge of the top third share its last places: each counts by the share of the tie that fits, the expected count
    /// under a random order of the ties, rounded to a whole product, so the result never depends on item IDs.
    public static func tasteTopThird(scores: [String: Double], labels: [String: OwnerLabel]) -> Rate {
        let scored = labels.values.filter { $0.taste != nil && scores[$0.itemID] != nil }
        let considered = scored.filter { $0.taste == .wouldConsider }
        let places = Int((Double(scored.count) / 3).rounded(.up))
        guard places > 0 else { return Rate(successes: 0, trials: considered.count) }
        let ranked = scored.map { scores[$0.itemID]! }.sorted(by: >)
        let edge = ranked[places - 1]
        let above = ranked.filter { $0 > edge }.count
        let tied = ranked.filter { $0 == edge }.count
        let share = Double(places - above) / Double(tied)
        let expected = considered.reduce(0.0) { total, label in
            let score = scores[label.itemID]!
            return total + (score > edge ? 1 : score == edge ? share : 0)
        }
        return Rate(successes: Int(expected.rounded()), trials: considered.count)
    }

    /// Arm 1's taste score: the personal profile's verdict when there is one, else the best verdict across the
    /// profiles; typical 1, compatible 0.5, off 0.
    public static func tasteScore(_ judgment: StyleJudgment, personalProfile: String?) -> Double {
        func value(_ verdict: StyleVerdict?) -> Double {
            switch verdict {
            case .typical: 1
            case .compatible: 0.5
            case .off, nil: 0
            }
        }
        if let personalProfile { return value(judgment.verdicts[personalProfile]) }
        return judgment.verdicts.values.map { value($0) }.max() ?? 0
    }

    /// Arm 5's scores, leave one out: minus the feature-print distance to the nearest other "would consider" product.
    public static func printScores(prints: [String: [Float]], labels: [String: OwnerLabel]) -> [String: Double] {
        let considered = labels.values.filter { $0.taste == .wouldConsider }.map(\.itemID).filter { prints[$0] != nil }
        var scores: [String: Double] = [:]
        for (itemID, print) in prints where labels[itemID]?.taste != nil {
            let distances = considered.filter { $0 != itemID }.compactMap { other in
                prints[other].map { Double(euclidean(print, $0)) }
            }
            if let nearest = distances.min() { scores[itemID] = -nearest }
        }
        return scores
    }

    static func euclidean(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }

    /// Of the attribute checks, the share marked right.
    public static func attributesRight(labels: [String: OwnerLabel]) -> Rate {
        let checked = labels.values.compactMap(\.attributesRight)
        return Rate(successes: checked.filter { $0 }.count, trials: checked.count)
    }

    /// The throughput of a run's calls.
    public static func throughput(_ calls: [BakeoffCall]) -> Throughput {
        let ended = calls.filter { $0.phase == .ended }.sorted {
            ($0.endedAt ?? $0.startedAt) < ($1.endedAt ?? $1.startedAt)
        }
        let started = calls.filter { $0.phase == .started }
        let latencies = ended.compactMap(\.latencySeconds).sorted()
        func percentile(_ fraction: Double) -> Double? {
            guard !latencies.isEmpty else { return nil }
            let rank = Int((fraction * Double(latencies.count)).rounded(.up))
            return latencies[min(max(rank, 1), latencies.count) - 1]
        }
        let judged = ended.filter { $0.errorKind == nil }
        var throughput = Throughput(
            calls: started.count, judged: judged.count, medianLatency: percentile(0.5), p95Latency: percentile(0.95),
            callsPerHourByWindow: [], sustainedPerHour: nil, errorsPerHundred: [:], firstThrottleAfter: nil,
            throttleLasted: nil, recovered: nil)
        guard let first = started.map(\.startedAt).min() else { return throughput }
        // Each invocation's own span, so the idle time between a stop and its resume is not counted as running.
        let window: TimeInterval = 15 * 60
        var activeSeconds: TimeInterval = 0
        let byInvocation = Dictionary(grouping: calls, by: \.invocation).values.sorted {
            ($0.map(\.startedAt).min() ?? first) < ($1.map(\.startedAt).min() ?? first)
        }
        for invocationCalls in byInvocation {
            let starts = invocationCalls.filter { $0.phase == .started }.map(\.startedAt)
            guard let start = starts.min() else { continue }
            let end = max(invocationCalls.compactMap(\.endedAt).max() ?? start, starts.max() ?? start)
            let span = end.timeIntervalSince(start)
            activeSeconds += span
            // Calls per hour in each 15-minute window; a last window cut short is scaled by its own length.
            let windows = max(Int((span / window).rounded(.up)), 1)
            var counts = Array(repeating: 0, count: windows)
            for begun in starts {
                counts[min(Int(begun.timeIntervalSince(start) / window), windows - 1)] += 1
            }
            for (index, count) in counts.enumerated() {
                let length = min(window, span - Double(index) * window)
                let hours = (index == windows - 1 && length > 0 ? length : window) / 3600
                throughput.callsPerHourByWindow.append(Double(count) / hours)
            }
        }
        let hours = activeSeconds / 3600
        if hours > 0 { throughput.sustainedPerHour = Double(judged.count) / hours }
        if !started.isEmpty {
            var kinds: [JudgeErrorKind: Int] = [:]
            for call in ended { if let kind = call.errorKind { kinds[kind, default: 0] += 1 } }
            throughput.errorsPerHundred = kinds.mapValues { Double($0) * 100 / Double(started.count) }
        }
        if let throttle = ended.first(where: { $0.errorKind?.isThrottle == true }), let at = throttle.endedAt {
            throughput.firstThrottleAfter = at.timeIntervalSince(first)
            let next = judged.compactMap(\.endedAt).filter { $0 > at }.min()
            throughput.recovered = next != nil
            throughput.throttleLasted = next.map { $0.timeIntervalSince(at) }
        }
        return throughput
    }
}
