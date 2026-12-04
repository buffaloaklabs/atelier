#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The improve sheet's text, apart from the view so it can be tested (decision 271). Lengths are feet and inches;
    /// on the plan +x is right and +z is down the page.
    enum ImproveText {
        /// The change from the input's report to the improvement's, whose scores are without deferrals, as the
        /// inspector shows them.
        static func delta(_ improvement: Improvement) -> ReportDelta {
            ReportDelta(before: improvement.reportBefore, after: improvement.report)
        }

        /// "coffee-table-1: 0′ 4″ right, 0′ 2″ up", and "turned to 90°" when it turned; one line per item moved.
        static func moves(_ improvement: Improvement) -> [String] {
            improvement.moves.map(move)
        }

        static func move(_ move: Improvement.Move) -> String {
            var parts: [String] = []
            let offset = move.offset
            if abs(offset.x) >= 0.0005 {
                parts.append("\(Length.feetAndInches(abs(offset.x))) \(offset.x > 0 ? "right" : "left")")
            }
            if abs(offset.z) >= 0.0005 {
                parts.append("\(Length.feetAndInches(abs(offset.z))) \(offset.z > 0 ? "down" : "up")")
            }
            if move.isTurned { parts.append("turned to \(InspectorText.yaw(move.yawTo))") }
            return "\(move.itemID): " + (parts.isEmpty ? "moved slightly" : parts.joined(separator: ", "))
        }

        /// The findings that score better (or now pass) when `better`, else those that score worse (or now fail):
        /// "Primary walkways, sofa-1, door-1: 0.80 → 1.00".
        static func findings(_ improvement: Improvement, better: Bool) -> [String] {
            let wanted: Set<ReportDelta.Change> =
                better ? [.better, .fixed] : [.worse, .newSoftFailure, .newHardFailure]
            return delta(improvement).findings.filter { wanted.contains($0.change) }.map(line)
        }

        private static func line(_ change: ReportDelta.FindingChange) -> String {
            guard let finding = change.after ?? change.before else { return "" }
            let names = finding.itemIDs + finding.openingIDs + finding.featureIDs
            var text = InspectorText.ruleName(finding.ruleID)
            if !names.isEmpty { text += ", " + names.joined(separator: ", ") }
            let before = change.before?.score.map(InspectorText.score) ?? "—"
            let after = change.after?.score.map(InspectorText.score) ?? "—"
            return text + ": \(before) → \(after)"
        }
    }
#endif
