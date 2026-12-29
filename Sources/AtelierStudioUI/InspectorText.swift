#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The inspector's text, apart from the views so it can be tested. Every number is Core's own; lengths are feet and
    /// inches.
    enum InspectorText {
        /// The multi-selection's heading: "3 items selected" (decision 620).
        static func selectionTitle(count: Int) -> String {
            "\(count) items selected"
        }

        /// How many of a multi-selection stay put when it moves or is removed, or `nil` for none (decision 621).
        static func heldNote(count: Int) -> String? {
            switch count {
            case 0: nil
            case 1: "1 is locked or carries a locked item, and stays put."
            default: "\(count) are locked or carry a locked item, and stay put."
            }
        }

        /// What a multi-selection takes: a drag, the arrow keys and Delete.
        static let selectionHint =
            "Drag any of them, or use the arrow keys, to move them together. Shift-click or ⌘-click adds or removes "
            + "an item."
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

        /// The rule's name for people, from Core's one table, which the plan's tags read too (decisions 261 and 294);
        /// its ID when no rule of the catalog has it.
        static func ruleName(_ id: RuleID) -> String {
            RuleCatalog.displayName(of: id)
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
            guard let measurement = FindingText.tellingMeasurement(of: finding) else { return nil }
            let failing = FindingText.isFailing(measurement)
            if let noun = PlanSceneBuilder.valueNoun(of: measurement, in: finding) {
                return "\(FindingText.value(measurement)) \(noun)"
            }
            if failing, let acceptable = measurement.acceptable, acceptable.lowerBound.isFinite,
                measurement.value < acceptable.lowerBound
            {
                let minimum = acceptable.lowerBound
                if minimum <= 0 {
                    let short = FindingText.value(minimum - measurement.value, unit: measurement.unit)
                    return "\(measurement.name), \(short) short"
                }
                let needs = FindingText.value(minimum, unit: measurement.unit)
                return "\(measurement.name) \(FindingText.value(measurement)) (needs \(needs))"
            }
            return "\(measurement.name) \(FindingText.value(measurement))"
        }

        /// What the selected item stands on: "dresser-1", "Floor", or "Nothing" for one that floats.
        static func standsOn(_ menu: StudioModel.StandingMenu) -> String {
            menu.isOnFloor ? "Floor" : menu.supportID ?? "Nothing"
        }

        /// The label of the row that shows how high things stand on `kind`: a bed's and a crib's mattress, any other's
        /// seat.
        static func seatHeightLabel(_ kind: FurnitureKind) -> String {
            kind == .bed || kind == .crib ? "Mattress" : "Seat"
        }

        /// "4′ 2″ high": how high a stacked item's top is above the floor.
        static func topHeight(_ item: PlacedItem) -> String {
            "\(Length.feetAndInches(Stacking.top(of: item))) high"
        }

        /// "0′ 5½″ too tall to fit under wallCabinet-1, whose bottom is 4′ 6″ high.", for an item that runs up into a hung
        /// built-in (decision 1854); `nil` for one that does not.
        static func tooTall(_ item: PlacedItem, in room: Room) -> String? {
            guard let above = Stacking.builtInAbove(item, in: room) else { return nil }
            return "\(Length.feetAndInches(above.depth)) too tall to fit under \(above.feature.id), whose bottom is "
                + "\(Length.feetAndInches(above.feature.bottom)) high."
        }

        /// "Its top is 0′ 6½″ above the ceiling, which is 8′ 0″ high.", or "… above the ceiling of Walk-in, …" for an item
        /// in a closet (decision 1999); `nil` for one that is under its ceiling.
        static func aboveCeiling(_ item: PlacedItem, in room: Room) -> String? {
            guard let passed = Stacking.ceilingPassed(by: item, in: room) else { return nil }
            return "Its top is \(Length.feetAndInches(passed.depth)) above the ceiling"
                + "\(passed.closet.map { " of \(ClosetText.title($0))" } ?? ""), which is "
                + "\(Length.feetAndInches(passed.height)) high."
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

        /// The inspector's editable yaw, in degrees without the sign: "270", or "22.5" when a tenth shows.
        static func yawField(_ degrees: Double) -> String {
            let tenths = (degrees * 10).rounded() / 10
            return tenths == tenths.rounded() ? String(format: "%.0f", tenths) : String(format: "%.1f", tenths)
        }

        /// A kind in words: `coffeeTable` → "Coffee table".
        static func kind(_ kind: FurnitureKind) -> String {
            ItemFactory.words(kind)
        }

        /// One row of the findings: the finding and whether the row names its rule. Of a rule's rows side by side only
        /// the first names it ("Everything reachable"); the rest show their items and value under it (decision 296).
        struct FindingLine: Equatable {
            var change: ReportDelta.FindingChange
            var namesRule: Bool
        }

        /// The findings the inspector lists, split in three: those that need attention (failing, or changed by the last
        /// edit), in `ReportDelta`'s order or with no delta failing first in catalog order; the rest, passing or
        /// deferred, which the inspector folds into a count; and those ignored now, which the Ignored group lists
        /// (decision 1413). Findings not applicable on both sides are left out, as is one that was ignored and is gone.
        /// In each part a rule's findings stand together where its first one stands, and only the first names the rule.
        static func findings(_ report: RuleReport, delta: ReportDelta?)
            -> (attention: [FindingLine], passing: [FindingLine], ignored: [FindingLine])
        {
            let all: [ReportDelta.FindingChange]
            if let delta {
                all = delta.findings.filter { change in
                    (change.after ?? change.before)?.status != .notApplicable || change.change != .unchanged
                }
            } else {
                let shown = zip(report.findings, report.findingIdentities).filter { $0.0.status != .notApplicable }
                let failing = shown.filter { $0.0.status == .fail }
                let rest = shown.filter { $0.0.status != .fail }
                all = (failing + rest).map { finding, identity in
                    ReportDelta.FindingChange(change: .unchanged, before: finding, after: finding, identity: identity)
                }
            }
            let needsAttention = { (change: ReportDelta.FindingChange) in
                change.change != .unchanged || (change.after ?? change.before)?.status == .fail
            }
            let judged = all.filter { ($0.after ?? $0.before)?.status != .ignored }
            return (
                grouped(judged.filter(needsAttention)), grouped(judged.filter { !needsAttention($0) }),
                grouped(all.filter { $0.after?.status == .ignored })
            )
        }

        /// The help on the score card's "2 ignored": "Without them: 0.77, invalid". `nil` for a report that ignores
        /// nothing, or that did not score, as during a drag.
        static func withoutIgnores(_ report: RuleReport) -> String? {
            guard let score = report.softScoreWithoutIgnores, let isValid = report.isValidWithoutIgnores else {
                return nil
            }
            return "Without them: \(InspectorText.score(score)), \(isValid ? "valid" : "invalid")"
        }

        /// How an ignored finding got worse, for its row: "Worse than when you ignored it: it was 0′ 5½″ and is now
        /// 0′ 8½″.", as the finding's message says it.
        static func worse(_ reason: String) -> String {
            "Worse than when you ignored it: \(reason)."
        }

        /// Gathers each rule's findings where its first one stands, keeping their order, and names the rule once.
        static func grouped(_ changes: [ReportDelta.FindingChange]) -> [FindingLine] {
            func rule(_ change: ReportDelta.FindingChange) -> RuleID? { (change.after ?? change.before)?.ruleID }
            var order: [RuleID?] = []
            var byRule: [RuleID?: [ReportDelta.FindingChange]] = [:]
            for change in changes {
                let id = rule(change)
                if byRule[id] == nil { order.append(id) }
                byRule[id, default: []].append(change)
            }
            return order.flatMap { id in
                (byRule[id] ?? []).enumerated().map { index, change in
                    FindingLine(change: change, namesRule: index == 0)
                }
            }
        }

        /// Whether a soft finding of the report fails, so Improve is offered beside the findings (decision 271).
        static func hasFailingSoftFinding(_ report: RuleReport) -> Bool {
            report.findings.contains { $0.severity != .hard && $0.status == .fail }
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

        /// The score the inspector shows: the last edit's score after, else the report's (ruling 10).
        static func currentScore(_ delta: ReportDelta?, current: RuleReport) -> Double {
            delta?.scoreAfter ?? current.softScore
        }

        /// Which way the score moved in the last edit.
        enum Trend: Equatable {
            case rose
            case fell
            case unchanged
        }

        /// The line under the score after an edit (ruling 10): "from 0.81" and which way it moved; `nil` with no edit.
        struct ChangeLine: Equatable {
            var text: String
            var trend: Trend
        }

        static func changeLine(_ delta: ReportDelta?) -> ChangeLine? {
            guard let delta else { return nil }
            let trend: Trend =
                delta.scoreAfter < delta.scoreBefore - ReportDelta.scoreTolerance
                ? .fell : delta.scoreAfter > delta.scoreBefore + ReportDelta.scoreTolerance ? .rose : .unchanged
            return ChangeLine(text: "from \(score(delta.scoreBefore))", trend: trend)
        }

        /// The score card's counts, hard first, zero kinds left out: "1 hard", "2 soft", "64 passing".
        static func counts(_ counts: FindingCounts) -> [String] {
            [
                counts.hard > 0 ? "\(counts.hard) hard" : nil,
                counts.soft > 0 ? "\(counts.soft) soft" : nil,
                counts.passing > 0 ? "\(counts.passing) passing" : nil,
            ].compactMap { $0 }
        }

        /// The folded findings' label: "64 passing", or "62 passing, unchanged" after an edit, since the fold then
        /// holds only the findings the edit left as they were, and the score card's count holds every passing one.
        static func passingFold(count: Int, afterEdit: Bool) -> String {
            afterEdit ? "\(count) passing, unchanged" : "\(count) passing"
        }
    }
#endif
