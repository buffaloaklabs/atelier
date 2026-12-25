#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// The inspector's History group (decision 1527): collapsed until asked for, the active layout's steps newest first.
    /// Undo and redo are the Edit menu's; an edit made since the layout was opened has Restore to Here (decision 1772).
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
                HistoryRow(step: step, names: names, model: model)
            }
            if model.canShowEarlierHistory {
                Button(HistoryText.earlier) { model.showEarlierHistory() }
                    .controlSize(.small)
            } else if history.hasEarlier {
                note(HistoryText.capped)
            }
            if model.hasStepsNotRestorable(history.steps) { note(HistoryText.someNotRestorable) }
            if let skipped = HistoryText.skipped(history) { note(skipped) }
        }

        private func note(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One step: the owner's request when there was one, what changed, when, and Restore to Here.
    private struct HistoryRow: View {
        let step: HistoryStep
        let names: HistoryNames
        let model: StudioModel
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                said
                if model.offersRestore(step) {
                    Button(HistoryText.restore) { Task { await model.restoreHistory(to: step) } }
                        .buttonStyle(.link)
                        .font(.system(size: 11))
                        .disabled(!model.canRestoreHistory)
                        .help(HistoryText.restoreHelp)
                        .accessibilityLabel("\(HistoryText.restore), \(HistoryText.detail(step))")
                }
            }
        }

        private var said: some View {
            let lines = HistoryText.lines(step, names: names)
            return VStack(alignment: .leading, spacing: 1) {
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
