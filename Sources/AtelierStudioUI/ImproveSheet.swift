#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// What a proposed improvement would do, in the repair sheet's manner: the soft score before and after, each item it
    /// moved or turned with how far, and each finding that scores better or worse. Accept applies it as one undoable
    /// step named "Improve" (decision 271).
    struct ImproveSheet: View {
        let model: StudioModel
        let proposal: Improvement

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Improve the Layout")
                        .font(.headline)
                    scores
                    if proposal.repaired {
                        Label(
                            "The layout failed a hard rule, so it was repaired first.", systemImage: "wrench.adjustable"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                    section("Moves", empty: "Nothing moves.", lines: ImproveText.moves(proposal))
                    section(
                        "Better", empty: "No finding scores higher.",
                        lines: ImproveText.findings(proposal, better: true))
                    section(
                        "Worse", empty: "No finding scores lower.", lines: ImproveText.findings(proposal, better: false)
                    )
                    if model.improvementLockedCount > 0 {
                        Text(
                            model.improvementLockedCount == 1
                                ? "1 item is locked, and Improve leaves it where it is."
                                : "\(model.improvementLockedCount) items are locked, and Improve leaves them where they are."
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    }
                }
            } buttons: {
                Button("Cancel", role: .cancel) { model.dismissImprovement() }
                    .keyboardShortcut(.cancelAction)
                Button("Accept") { Task { await model.acceptImprovement() } }
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: 460)
        }

        private var scores: some View {
            HStack(spacing: 6) {
                Text("Soft score").foregroundStyle(.secondary)
                Text(InspectorText.score(ImproveText.delta(proposal).scoreBefore))
                Text("→").foregroundStyle(.secondary)
                Text(InspectorText.score(ImproveText.delta(proposal).scoreAfter))
            }
            .font(.callout.monospacedDigit())
        }

        private func section(_ title: String, empty: String, lines: [String]) -> some View {
            SheetSection(title: title, empty: empty, lines: lines)
        }
    }
#endif
