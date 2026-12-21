import Foundation

extension RuleConstants {
    /// How much further outside its range a measurement of `rule`'s `key`, in `unit`, may lie than when its finding was
    /// ignored before the ignore stops covering it: `ignoredFindingToleranceOverrides` for the key when it lists it,
    /// else the tolerance for the unit (decision 1406).
    public func ignoredFindingTolerance(rule: RuleID, key: String, unit: RuleMeasurement.Unit) -> Double {
        if let tolerance = ignoredFindingToleranceOverrides["\(rule.rawValue)/\(key)"] { return tolerance }
        switch unit {
        case .meters: return ignoredFindingLengthTolerance
        case .degrees: return ignoredFindingAngleTolerance
        case .ratio: return ignoredFindingRatioTolerance
        }
    }
}

/// Whether an ignore still covers a finding: it does until the situation gets worse (decision 1406).
public enum IgnoredFindings {
    public enum Verdict: Sendable, Equatable {
        /// The finding is the one ignored and no worse than it was.
        case covered
        /// The finding is the one ignored and has gotten worse; `reason` says how, as a clause for a person, lengths in
        /// feet and inches, such as "it was 0′ 5½″ and is now 0′ 8½″".
        case worse(reason: String)
        /// Another finding, or the one ignored now losing nothing: judged as written.
        case unrelated
    }

    /// `ignore`'s verdict on `finding`, whose identity in its report is `identity`.
    ///
    /// Another identity is `unrelated`, as is a finding that loses nothing now. A finding of the identity ignored is
    /// `worse`, checked in this order, when a measurement could not be measured; when it names an item or opening its
    /// rule reads as a hit set that the ignore did not accept; when its measurements under the ignore's key lie further
    /// outside their range (`excess`) than the stored value did, by more than the key's tolerance; or when, soft, it
    /// scores more than `ignoredFindingScoreTolerance` under the stored score. Otherwise it is `covered`.
    public static func verdict(
        _ ignore: IgnoredFinding, on finding: RuleFinding, identity: FindingIdentity, constants: RuleConstants
    ) -> Verdict {
        guard identity == ignore.identity, finding.ruleID == identity.ruleID else { return .unrelated }
        // Checked before whether the finding can be ignored, which an unmeasured one never can, so the person is told
        // why the ignore no longer holds.
        if finding.status != .notApplicable && !finding.measurements.allSatisfy(\.isMeasured) {
            return .worse(reason: "it could not be measured")
        }
        guard finding.canBeIgnored else { return .unrelated }
        if let added = addedHits(of: finding, beyond: ignore) {
            return .worse(reason: added)
        }
        if let reason = valueWorse(ignore, finding, constants) { return .worse(reason: reason) }
        if case .soft = finding.severity, let then = ignore.score, let now = finding.score,
            now < then - constants.ignoredFindingScoreTolerance - comparisonSlack
        {
            return .worse(reason: "it scored \(scoreText(then)) and now scores \(scoreText(now))")
        }
        return .covered
    }

    /// How far `value` lies outside `measurement`'s range: the acceptable range for a hard finding, the ideal for a soft
    /// one (the acceptable when it has no ideal); 0 with no range.
    static func excess(_ measurement: RuleMeasurement, value: Double, severity: Severity) -> Double {
        let range: ClosedRange<Double>? =
            switch severity {
            case .hard: measurement.acceptable
            case .soft: measurement.ideal ?? measurement.acceptable
            }
        guard let range else { return 0 }
        return max(range.lowerBound - value, value - range.upperBound, 0)
    }

    /// Room for the rounding of a report's values (0.1 mm, 0.0001° or ratio) and of float arithmetic, so a value exactly
    /// at the tolerance is covered.
    private static let comparisonSlack = 1e-9

    /// The clause naming the IDs `finding` reads as a hit set that `ignore` did not accept, such as "plant-2 is now in it
    /// too"; `nil` when there are none.
    private static func addedHits(of finding: RuleFinding, beyond ignore: IgnoredFinding) -> String? {
        guard let policy = FindingIdentityPolicy.policy(for: finding.ruleID, key: ignore.identity.key) else {
            return nil
        }
        var added: [String] = []
        if case .all(.accepted) = policy.items {
            added += finding.itemIDs.filter { !ignore.acceptedItemIDs.contains($0) }
        }
        if policy.openings == .accepted {
            added += finding.openingIDs.filter { !ignore.acceptedOpeningIDs.contains($0) }
        }
        var seen: Set<String> = []
        added = added.filter { seen.insert($0).inserted }
        guard !added.isEmpty else { return nil }
        return added.count == 1 ? "\(added[0]) is now in it too" : "\(listed(added)) are now in it too"
    }

    /// The clause saying how the measurement under the ignore's key got worse, or `nil` when it lies no further outside
    /// its range than the stored value did, past the tolerance.
    private static func valueWorse(_ ignore: IgnoredFinding, _ finding: RuleFinding, _ constants: RuleConstants)
        -> String?
    {
        guard let stored = ignore.value else { return nil }
        var worst: (measurement: RuleMeasurement, excess: Double)?
        for measurement in finding.measurements where measurement.key == ignore.identity.key {
            let excess = excess(measurement, value: measurement.value, severity: finding.severity)
            if worst.map({ excess > $0.excess }) ?? true { worst = (measurement, excess) }
        }
        guard let worst else { return nil }
        let measurement = worst.measurement
        let then = excess(measurement, value: stored, severity: finding.severity)
        let tolerance = constants.ignoredFindingTolerance(
            rule: finding.ruleID, key: ignore.identity.key, unit: measurement.unit)
        guard worst.excess > then + tolerance + comparisonSlack else { return nil }
        return "it was \(valueText(stored, unit: ignore.unit ?? measurement.unit)) and is now "
            + "\(valueText(measurement.value, unit: measurement.unit))"
    }

    /// A value as the studio shows it: a length in feet and inches, an angle in whole degrees, a ratio to two decimals.
    private static func valueText(_ value: Double, unit: RuleMeasurement.Unit) -> String {
        switch unit {
        case .meters: Length.feetAndInches(value)
        case .degrees: String(format: "%.0f°", value)
        case .ratio: String(format: "%.2f", value)
        }
    }

    /// A score to two decimals, as the studio shows one.
    private static func scoreText(_ score: Double) -> String {
        String(format: "%.2f", score)
    }

    /// "a", "a and b", "a, b and c".
    private static func listed(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }
}
