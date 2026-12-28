#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// A rule's findings that need attention, as one card (decision 414): outlined in the hard color for a hard
    /// finding, the border color for a soft one; the rule's name after a filled square (hard) or a dashed outline
    /// (soft), "Hard" or "Soft · 0.62" on the right, and each finding's subject under it, a finding after the first of
    /// its rule in decision 296's shape.
    struct FindingCard: View {
        let model: StudioModel
        let lines: [InspectorText.FindingLine]
        @Environment(\.studioColors) private var colors
        @Environment(\.itemNames) private var itemNames

        /// The lines in cards: a card starts at each line that names its rule.
        static func cards(_ lines: [InspectorText.FindingLine]) -> [[InspectorText.FindingLine]] {
            var cards: [[InspectorText.FindingLine]] = []
            for line in lines {
                if line.namesRule || cards.isEmpty { cards.append([line]) } else { cards[cards.count - 1].append(line) }
            }
            return cards
        }

        private var first: RuleFinding? { lines.first.flatMap { $0.change.after ?? $0.change.before } }

        private var isHard: Bool { first?.severity == .hard }

        var body: some View {
            if let first {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .center, spacing: 6) {
                        marker
                        Text(InspectorText.ruleName(first.ruleID))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(first.status == .fail ? (isHard ? colors.hard : colors.soft) : colors.text)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        Text(FindingCard.trailing(first))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(colors.secondaryText)
                            .lineLimit(1)
                    }
                    ForEach(lines.indices, id: \.self) { index in
                        FindingSubject(change: lines[index].change)
                            .modifier(
                                IgnoreOffer(model: model, change: lines[index].change, showsButton: true))
                    }
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(colors.card, in: RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(isHard && first.status == .fail ? colors.hard : colors.border, lineWidth: 1)
                )
                .help(
                    first.message.isEmpty
                        ? first.ruleID.rawValue : "\(itemNames.naming(first.message)) (\(first.ruleID.rawValue))")
            }
        }

        @ViewBuilder
        private var marker: some View {
            if isHard {
                Rectangle().fill(colors.hard).frame(width: 9, height: 9)
            } else {
                Rectangle()
                    .strokeBorder(colors.soft, style: StrokeStyle(lineWidth: 1.5, dash: [2, 1.5]))
                    .frame(width: 9, height: 9)
            }
        }

        /// "Hard", or "Soft · 0.62": the kind and a soft finding's score.
        static func trailing(_ finding: RuleFinding) -> String {
            guard finding.severity != .hard else { return "Hard" }
            return finding.score.map { "Soft · \(InspectorText.score($0))" } ?? "Soft"
        }
    }

    /// One finding's line in a card: its change badge, what it names and its telling measurement, the IDs monospaced.
    struct FindingSubject: View {
        let change: ReportDelta.FindingChange
        @Environment(\.studioColors) private var colors
        @Environment(\.itemNames) private var itemNames

        var body: some View {
            if let finding = change.after ?? change.before {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let label = InspectorText.change(change.change) {
                        Text(label.uppercased())
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(FindingRow.badgeColor(change.change, colors: colors))
                    }
                    FindingRow.subjectText(finding, change: change, names: itemNames, colors: colors)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let before = change.before?.score, let after = change.after?.score, change.change != .unchanged {
                        Text("\(InspectorText.score(before)) → \(InspectorText.score(after))")
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(colors.secondaryText)
                    }
                }
            }
        }
    }

    /// One passing finding in the fold: a check in the ring's pass color, its rule and measured value, its score.
    /// A row after the first of its rule leaves the rule's name to that row (decision 296).
    struct FindingRow: View {
        /// What Ignore… acts on; `nil` offers none, for a finding of a layout that is not the session's.
        let model: StudioModel?
        let change: ReportDelta.FindingChange
        var namesRule = true
        @Environment(\.studioColors) private var colors
        @Environment(\.itemNames) private var itemNames

        private var finding: RuleFinding? { change.after ?? change.before }

        var body: some View {
            if let finding {
                if let model {
                    line(finding).modifier(IgnoreOffer(model: model, change: change))
                } else {
                    line(finding)
                }
            }
        }

        private func line(_ finding: RuleFinding) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                statusSymbol(finding)
                    .frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if namesRule {
                            Text(InspectorText.ruleName(finding.ruleID))
                                .font(.callout)
                                .foregroundStyle(colors.text)
                                .lineLimit(2)
                        }
                        if let label = InspectorText.change(change.change) {
                            Text(label.uppercased())
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(FindingRow.badgeColor(change.change, colors: colors))
                        }
                    }
                    FindingRow.subjectText(finding, change: change, names: itemNames, colors: colors)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Text(trailing(finding))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(colors.secondaryText)
                    .lineLimit(1)
            }
            .help(
                finding.message.isEmpty
                    ? finding.ruleID.rawValue : "\(itemNames.naming(finding.message)) (\(finding.ruleID.rawValue))"
            )
        }

        @ViewBuilder
        private func statusSymbol(_ finding: RuleFinding) -> some View {
            switch (finding.status, finding.severity) {
            case (.fail, .hard):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(colors.hard)
            case (.fail, _):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.soft)
            case (.deferred, _):
                Image(systemName: "arrow.uturn.down.circle").foregroundStyle(colors.secondaryText)
            case (.ignored, _):
                Image(systemName: "eye.slash").foregroundStyle(colors.secondaryText)
            case (.pass, _):
                Image(systemName: "checkmark").foregroundStyle(colors.ringPass)
            case (.notApplicable, _):
                Image(systemName: "minus.circle").foregroundStyle(colors.secondaryText)
            }
        }

        /// A change badge's color: new failures and worse in the status colors, better and fixed in the accent.
        static func badgeColor(_ change: ReportDelta.Change, colors: StudioColors) -> Color {
            switch change {
            case .newHardFailure: colors.hard
            case .newSoftFailure, .worse: colors.soft
            case .better, .fixed: colors.accent
            case .unchanged: colors.secondaryText
            }
        }

        /// The items, openings and features the finding names, monospaced at 11.5 pt, and its telling measurement at
        /// 12 pt.
        static func subjectText(
            _ finding: RuleFinding, change: ReportDelta.FindingChange, names: PlanItemNames, colors: StudioColors
        ) -> Text {
            let subjects = finding.itemIDs.map { names[$0] } + finding.openingIDs + finding.featureIDs
            let named = subjects.joined(separator: ", ")
            // A passing hard finding's value says nothing ("0′ 0″ outside"); a failure's or a soft score's does.
            let telling = finding.status == .fail || finding.severity != .hard || change.change != .unchanged
            let measured = telling ? InspectorText.measured(finding) : nil
            var text = Text("")
            if !named.isEmpty {
                text = Text(named).font(.system(size: 11.5, design: .monospaced))
            }
            if let measured {
                let words = Text((named.isEmpty ? "" : " · ") + measured).font(.system(size: 12))
                text = Text("\(text)\(words)")
            }
            return text.foregroundStyle(colors.secondaryText)
        }

        /// The score, or its change: "0.80 → 0.62"; a hard finding has no score and shows its status.
        private func trailing(_ finding: RuleFinding) -> String {
            // Before the score, which an ignored finding has and which counts for nothing.
            if finding.status == .ignored { return "ignored" }
            if let before = change.before?.score, let after = change.after?.score, change.change != .unchanged {
                return "\(InspectorText.score(before)) → \(InspectorText.score(after))"
            }
            if let score = finding.score { return InspectorText.score(score) }
            switch finding.status {
            case .pass: return "pass"
            case .fail: return "fail"
            case .deferred: return "deferred"
            case .ignored: return "ignored"
            case .notApplicable: return "—"
            }
        }
    }
#endif
