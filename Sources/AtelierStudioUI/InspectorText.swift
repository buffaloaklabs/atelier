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

        /// "Invalid: passageConnectivity 1′ 8″ (needs 2′ 6″)" for the report's first hard failure; `nil` when the
        /// report is valid. A hard failure with no measurement names its rule alone.
        static func invalidBanner(_ report: RuleReport) -> String? {
            guard !report.isValid else { return nil }
            guard let finding = report.findings.first(where: { $0.severity == .hard && $0.status == .fail }) else {
                return "Invalid"
            }
            var text = "Invalid: \(finding.ruleID.rawValue)"
            if let measured = measured(finding) { text += " " + measured }
            return text
        }

        /// The finding's telling measurement, the first outside its acceptable range (else the first), with what it
        /// needs when it falls short of a minimum: "1′ 8″ (needs 2′ 6″)", "0′ 4″ overlap".
        static func measured(_ finding: RuleFinding) -> String? {
            let failing = finding.measurements.first { measurement in
                measurement.acceptable.map { !$0.contains(measurement.value) } ?? false
            }
            guard let measurement = failing ?? finding.measurements.first else { return nil }
            var text = value(measurement)
            if let noun = noun(measurement, in: finding) { text += " " + noun }
            if failing != nil, let acceptable = measurement.acceptable, acceptable.lowerBound.isFinite,
                measurement.value < acceptable.lowerBound
            {
                text += " (needs \(value(acceptable.lowerBound, unit: measurement.unit)))"
            }
            return text
        }

        /// What a value measures when the rule's name does not say it, as the plan's tags print it.
        private static func noun(_ measurement: RuleMeasurement, in finding: RuleFinding) -> String? {
            switch measurement.key {
            case "overlap": "overlap"
            case "outside": "outside"
            case "wallGap": "off the wall"
            case "openingOverlap": finding.openingIDs.first.map { "over " + $0 }
            default: nil
            }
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
            var words = ""
            for character in kind.rawValue {
                if character.isUppercase { words += " " + character.lowercased() } else { words.append(character) }
            }
            return words.prefix(1).uppercased() + words.dropFirst()
        }

        /// What the inspector lists when there is no delta: every finding but those not applicable, failing ones first,
        /// each group in catalog order.
        static func findingsWithoutDelta(_ report: RuleReport) -> [ReportDelta.FindingChange] {
            let shown = report.findings.filter { $0.status != .notApplicable }
            let failing = shown.filter { $0.status == .fail }
            let rest = shown.filter { $0.status != .fail }
            return (failing + rest).map { ReportDelta.FindingChange(change: .unchanged, before: $0, after: $0) }
        }

        /// The findings with a delta, without those not applicable on both sides.
        static func findings(_ delta: ReportDelta) -> [ReportDelta.FindingChange] {
            delta.findings.filter { change in
                (change.after ?? change.before)?.status != .notApplicable || change.change != .unchanged
            }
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
