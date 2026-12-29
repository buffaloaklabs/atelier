#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// What a proposed repair would do: each item it moved or turned, each soft finding it lowered, and the score
    /// before and after; or why it cannot repair the layout. Accept applies it as one undoable step.
    struct RepairSheet: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let proposal: RepairResult

        private var changes: [RepairEntry] {
            proposal.log.filter { $0.action != .kept && $0.action != .rejected }
        }

        /// What moves and why, a line each, with each rule by its name for people.
        static func moves(_ changes: [RepairEntry]) -> [String] {
            changes.map { "\($0.itemID): \(ProblemText.namingRules($0.note))" }
        }

        /// Each soft finding the repair lowers, with its rule by its name for people.
        static func costs(_ losses: [SoftLoss]) -> [String] {
            losses.map { ProblemText.namingRules($0.description) }
        }

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text(proposal.rejection == nil ? "Repair the Layout" : "The Layout Cannot Be Repaired")
                        .font(.headline)
                    if let rejection = proposal.rejection {
                        Label(ProblemText.namingRules(rejection.message), systemImage: "xmark.octagon")
                            .foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        scores
                        section("Moves", empty: "Nothing moves.", lines: Self.moves(changes))
                        section(
                            "What It Costs", empty: "No soft finding scores lower.",
                            lines: Self.costs(proposal.softLosses))
                    }
                    if model.repairLockedCount > 0 {
                        Text(
                            model.repairLockedCount == 1
                                ? "1 item is locked, and repair leaves it where it is."
                                : "\(model.repairLockedCount) items are locked, and repair leaves them where they are."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }
            } buttons: {
                Button("Cancel", role: .cancel) { model.dismissRepair() }
                    .keyboardShortcut(.cancelAction)
                Button("Accept") { Task { await model.acceptRepair() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(proposal.layout == nil)
            }
            .frame(width: 460)
        }

        private var scores: some View {
            HStack(spacing: 6) {
                Text("Soft score").foregroundStyle(.secondary)
                Text(InspectorText.score(proposal.softScoreBefore))
                Text("→").foregroundStyle(.secondary)
                Text(proposal.softScoreAfter.map(InspectorText.score) ?? "—")
            }
            .font(.callout.monospacedDigit())
        }

        private func section(_ title: String, empty: String, lines: [String]) -> some View {
            SheetSection(title: title, empty: empty, lines: lines)
        }
    }

    /// A titled list in a proposal's sheet, or what it says when the list is empty; repair's and Improve's sheets share
    /// it.
    struct SheetSection: View {
        let title: String
        let empty: String
        let lines: [String]

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeading(title)
                if lines.isEmpty {
                    Text(empty).font(.callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(lines.indices, id: \.self) { index in
                                Text(lines[index])
                                    .font(.callout)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    // Tall enough for every line up to 160 points, so a short list is never cut off.
                    .frame(minHeight: min(CGFloat(lines.count) * 20, 160), maxHeight: 160)
                }
            }
        }
    }
#endif
