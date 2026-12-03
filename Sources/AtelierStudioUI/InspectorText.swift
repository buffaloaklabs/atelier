#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The inspector's text, apart from the views so it can be tested. Every number is Core's own; lengths are feet and
    /// inches.
    enum InspectorText {
        /// A score to two decimals.
        static func score(_ value: Double) -> String {
            String(format: "%.2f", value)
        }

        /// "0.81", or "0.81 → 0.77" from the last edit's delta, whose scores are without deferrals so layouts under
        /// different profiles compare on one scale.
        static func score(_ delta: ReportDelta?, current: RuleReport) -> String {
            guard let delta else { return score(current.softScore) }
            return "\(score(delta.scoreBefore)) → \(score(delta.scoreAfter))"
        }

        /// "Invalid: Everything reachable, narrowest walkway 1′ 8″ (needs 2′ 0″)" for the report's first hard failure,
        /// named as the rule names itself for people; `nil` when the report is valid. A hard failure with no
        /// measurement names its rule alone.
        static func invalidBanner(_ report: RuleReport) -> String? {
            guard !report.isValid else { return nil }
            guard let finding = report.findings.first(where: { $0.severity == .hard && $0.status == .fail }) else {
                return "Invalid"
            }
            var text = "Invalid: \(ruleName(finding.ruleID))"
            if let measured = measured(finding) { text += ", " + measured }
            return text
        }

        /// Each rule's name for people, from the rules themselves ("Door swing clear"), by ID (decision 261).
        static let ruleNames: [RuleID: String] = Dictionary(
            RuleCatalog.standard.rules.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })

        /// The rule's name for people; its ID when no rule of the catalog has it.
        static func ruleName(_ id: RuleID) -> String {
            ruleNames[id] ?? id.rawValue
        }

        /// The finding's telling measurement, the first outside its acceptable range (else the first), as a person
        /// reads it: what it measures and its value, with what it needs when it falls short of a minimum.
        ///
        /// - With Core's value noun (`PlanSceneBuilder.valueNoun`): "0′ 4″ overlap", "0′ 3″ over door-1".
        /// - Short of a positive minimum: "narrowest walkway 1′ 8″ (needs 2′ 0″)".
        /// - Below a minimum of zero, where the value is how far it falls short: "under the front of armchair-1, 4′ 0″
        ///   short".
        /// - Otherwise: "reach into the swing 0′ 5½″".
        static func measured(_ finding: RuleFinding) -> String? {
            let failing = finding.measurements.first { measurement in
                measurement.acceptable.map { !$0.contains(measurement.value) } ?? false
            }
            guard let measurement = failing ?? finding.measurements.first else { return nil }
            if let noun = PlanSceneBuilder.valueNoun(of: measurement, in: finding) {
                return "\(value(measurement)) \(noun)"
            }
            if failing != nil, let acceptable = measurement.acceptable, acceptable.lowerBound.isFinite,
                measurement.value < acceptable.lowerBound
            {
                let minimum = acceptable.lowerBound
                if minimum <= 0 {
                    let short = value(minimum - measurement.value, unit: measurement.unit)
                    return "\(measurement.name), \(short) short"
                }
                return "\(measurement.name) \(value(measurement)) (needs \(value(minimum, unit: measurement.unit)))"
            }
            return "\(measurement.name) \(value(measurement))"
        }

        /// A measured value: a length in feet and inches, an angle in whole degrees, a ratio to two decimals.
        static func value(_ measurement: RuleMeasurement) -> String {
            value(measurement.value, unit: measurement.unit)
        }

        static func value(_ value: Double, unit: RuleMeasurement.Unit) -> String {
            switch unit {
            case .meters: Length.feetAndInches(value)
            case .degrees: String(format: "%.0f°", value)
            case .ratio: String(format: "%.2f", value)
            }
        }

        /// "7′ 0″ × 3′ 0″ × 2′ 8″": width, depth and height.
        static func size(_ size: ItemSize) -> String {
            [size.width, size.depth, size.height].map(Length.feetAndInches).joined(separator: " × ")
        }

        /// "x 9′ 10″, z 8′ 6″" in the room's frame.
        static func position(_ position: Vec2) -> String {
            "x \(Length.feetAndInches(position.x)), z \(Length.feetAndInches(position.z))"
        }

        /// "180°".
        static func yaw(_ degrees: Double) -> String {
            String(format: "%.0f°", degrees)
        }

        /// A kind in words: `coffeeTable` → "Coffee table".
        static func kind(_ kind: FurnitureKind) -> String {
            ItemFactory.words(kind)
        }

        /// The findings the inspector lists, split in two: those that need attention (failing, or changed by the last
        /// edit), in `ReportDelta`'s order or with no delta failing first in catalog order; and the rest, passing or
        /// deferred, which the inspector folds into a count. Findings not applicable on both sides are left out.
        static func findings(_ report: RuleReport, delta: ReportDelta?)
            -> (attention: [ReportDelta.FindingChange], passing: [ReportDelta.FindingChange])
        {
            let all: [ReportDelta.FindingChange]
            if let delta {
                all = delta.findings.filter { change in
                    (change.after ?? change.before)?.status != .notApplicable || change.change != .unchanged
                }
            } else {
                let shown = report.findings.filter { $0.status != .notApplicable }
                let failing = shown.filter { $0.status == .fail }
                let rest = shown.filter { $0.status != .fail }
                all = (failing + rest).map { ReportDelta.FindingChange(change: .unchanged, before: $0, after: $0) }
            }
            let needsAttention = { (change: ReportDelta.FindingChange) in
                change.change != .unchanged || (change.after ?? change.before)?.status == .fail
            }
            return (all.filter(needsAttention), all.filter { !needsAttention($0) })
        }

        /// A change in words for its badge; `nil` for `unchanged`.
        static func change(_ change: ReportDelta.Change) -> String? {
            switch change {
            case .newHardFailure, .newSoftFailure: "New"
            case .worse: "Worse"
            case .better: "Better"
            case .fixed: "Fixed"
            case .unchanged: nil
            }
        }
    }
#endif
