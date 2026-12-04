#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// What a proposed repair would do: each item it moved or turned, each soft finding it lowered, and the score
    /// before and after; or why it cannot repair the layout. Accept applies it as one undoable step.
    struct RepairSheet: View {
        let model: StudioModel
        let proposal: RepairResult

        private var changes: [RepairEntry] {
            proposal.log.filter { $0.action != .kept && $0.action != .rejected }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(proposal.rejection == nil ? "Repair the Layout" : "The Layout Cannot Be Repaired")
                    .font(.headline)
                if let rejection = proposal.rejection {
                    Label(rejection.message, systemImage: "xmark.octagon")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    scores
                    section("Moves", empty: "Nothing moves.", lines: changes.map { "\($0.itemID): \($0.note)" })
                    section(
                        "What It Costs", empty: "No soft finding scores lower.",
                        lines: proposal.softLosses.map(\.description))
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
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.dismissRepair() }
                        .keyboardShortcut(.cancelAction)
                    Button("Accept") { Task { await model.acceptRepair() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(proposal.layout == nil)
                }
            }
            .padding(20)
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
                Text(title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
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
