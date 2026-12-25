#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The inspector's History group (decision 1527): collapsed until asked for, the active layout's steps newest first.
    /// It only shows them; undo and redo are the Edit menu's.
    struct HistorySection: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            DisclosureGroup(isExpanded: $model.showsHistory) {
                Card { content }
                    .padding(.top, 4)
            } label: {
                SectionHeading(HistoryText.title)
            }
        }

        @ViewBuilder
        private var content: some View {
            if let shown = model.shownHistory {
                VStack(alignment: .leading, spacing: 8) {
                    if let history = shown.history {
                        steps(history)
                    } else {
                        note(HistoryText.unavailable).help(shown.problem ?? "")
                    }
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            }
        }

        @ViewBuilder
        private func steps(_ history: LayoutHistory) -> some View {
            let names = model.historyNames
            if history.steps.isEmpty { note(history.hasEarlier ? HistoryText.noneRecent : HistoryText.empty) }
            ForEach(history.steps) { step in
                HistoryRow(step: step, names: names)
            }
            if model.canShowEarlierHistory {
                Button(HistoryText.earlier) { model.showEarlierHistory() }
                    .controlSize(.small)
            } else if history.hasEarlier {
                note(HistoryText.capped)
            }
            if let skipped = HistoryText.skipped(history) { note(skipped) }
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One step: the owner's request when there was one, what changed, and when.
    private struct HistoryRow: View {
        let step: HistoryStep
        let names: HistoryNames
        @Environment(\.studioColors) private var colors

        var body: some View {
            let lines = HistoryText.lines(step, names: names)
            VStack(alignment: .leading, spacing: 1) {
                if let request = HistoryText.request(step) {
                    Text(request)
                        .font(.callout)
                        .italic()
                        .foregroundStyle(colors.text)
                        .lineLimit(4)
                        .help(request)
                }
                ForEach(lines.indices, id: \.self) { index in
                    Text(lines[index])
                        .font(.callout)
                        .foregroundStyle(colors.text)
                }
                Text(HistoryText.detail(step))
                    .font(.system(size: 11))
                    .foregroundStyle(colors.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }
#endif
