#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// One finding in the inspector: its status, rule and measured value, its score or the score's change, and what
    /// the change was. A row after the first of its rule leaves the rule's name to that row (decision 296).
    struct FindingRow: View {
        let change: ReportDelta.FindingChange
        var namesRule = true

        private var finding: RuleFinding? { change.after ?? change.before }

        var body: some View {
            if let finding {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    statusSymbol(finding)
                        .frame(width: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            if namesRule {
                                Text(InspectorText.ruleName(finding.ruleID))
                                    .font(.callout)
                                    .lineLimit(2)
                            }
                            if let label = InspectorText.change(change.change) {
                                Text(label.uppercased())
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(badgeColor)
                            }
                        }
                        Text(subject(finding))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Text(trailing(finding))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .help(
                    finding.message.isEmpty
                        ? finding.ruleID.rawValue : "\(finding.message) (\(finding.ruleID.rawValue))")
            }
        }

        @ViewBuilder
        private func statusSymbol(_ finding: RuleFinding) -> some View {
            switch (finding.status, finding.severity) {
            case (.fail, .hard):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
            case (.fail, _):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            case (.deferred, _):
                Image(systemName: "arrow.uturn.down.circle").foregroundStyle(.secondary)
            case (.pass, _):
                Image(systemName: "checkmark.circle").foregroundStyle(.green)
            case (.notApplicable, _):
                Image(systemName: "minus.circle").foregroundStyle(.tertiary)
            }
        }

        private var badgeColor: Color {
            switch change.change {
            case .newHardFailure: .red
            case .newSoftFailure, .worse: .orange
            case .better, .fixed: .green
            case .unchanged: .secondary
            }
        }

        /// The items, openings and features the finding names, and its telling measurement.
        private func subject(_ finding: RuleFinding) -> String {
            let names = (finding.itemIDs + finding.openingIDs + finding.featureIDs).joined(separator: ", ")
            // A passing hard finding's value says nothing ("0′ 0″ outside"); a failure's or a soft score's does.
            let telling = finding.status == .fail || finding.severity != .hard || change.change != .unchanged
            let measured = telling ? InspectorText.measured(finding) : nil
            return [names.isEmpty ? nil : names, measured].compactMap { $0 }.joined(separator: " · ")
        }

        /// The score, or its change: "0.80 → 0.62"; a hard finding has no score and shows its status.
        private func trailing(_ finding: RuleFinding) -> String {
            if let before = change.before?.score, let after = change.after?.score, change.change != .unchanged {
                return "\(InspectorText.score(before)) → \(InspectorText.score(after))"
            }
            if let score = finding.score { return InspectorText.score(score) }
            switch finding.status {
            case .pass: return "pass"
            case .fail: return "fail"
            case .deferred: return "deferred"
            case .notApplicable: return "—"
            }
        }
    }
#endif
