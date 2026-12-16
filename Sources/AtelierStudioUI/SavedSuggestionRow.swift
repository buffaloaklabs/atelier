#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A piece saved from a suggestion's import (decision 873): its name, "Saved for sofa-1", and Use for sofa-1,
    /// which puts it on the item as one undoable step, and Done, which leaves it in the catalog alone.
    struct SavedSuggestionRow: View {
        let model: StudioModel
        let saved: StudioModel.SavedSuggestion
        @Environment(\.studioColors) private var colors

        var body: some View {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(colors.done)
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 3) {
                    Text(saved.name)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("Saved for \(saved.target.itemID) in \(saved.target.roomSlug) / \(saved.target.variant)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let source = saved.source, let credit = model.suggestionCredit(forSource: source) {
                        Text(credit)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        Button("Use for \(saved.target.itemID)") { Task { await model.useSaved(saved.id) } }
                            .disabled(!model.canUseSaved(saved))
                            .help(model.useSavedHelp(saved))
                        Button("Done") { model.forgetSaved(saved.id) }
                            .help("Keep the piece in the catalog without using it")
                    }
                    .controlSize(.small)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .help("\(saved.name)\nImported from a suggestion for \(saved.target.itemID)")
        }
    }
#endif
