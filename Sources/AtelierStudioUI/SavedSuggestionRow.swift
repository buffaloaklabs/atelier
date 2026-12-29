#if os(macOS)
    import AtelierStudio
    import SwiftUI

    /// A piece saved from a suggestion's import (decision 873): the product's thumbnail as Suggest… showed it (decision
    /// 1032), its name, that it is not on the item yet, and Use for sofa-1, which puts it there as one undoable step, and
    /// Don't Use, which leaves it in the catalog alone.
    struct SavedSuggestionRow: View {
        let model: StudioModel
        let saved: StudioModel.SavedSuggestion
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    // The thumbnail Suggest… showed, through the same policy and loader, held in memory only (decision
                    // 1032); the check that it was saved sits on its corner.
                    SuggestionThumbnail(
                        cache: model.savedSuggestionThumbnails, request: saved.thumbnail, name: saved.name,
                        credits: saved.source.flatMap { model.suggestionCredit(forSource: $0) }.map { [$0] } ?? []
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, colors.done)
                            .font(.system(size: 14))
                            .offset(x: 4, y: 4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(saved.name)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(
                            SuggestionSheetText.saved(
                                for: saved.target.itemID, room: model.roomName(saved.target.roomSlug),
                                layout: model.layoutName(saved.target.variant, inRoom: saved.target.roomSlug))
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        if let source = saved.source, let credit = model.suggestionCredit(forSource: source) {
                            Text(credit)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // The buttons under the whole row, so the thumbnail leaves them their full width.
                HStack(spacing: 6) {
                    Button(model.useSavedTitle(saved)) { Task { await model.useSaved(saved.id) } }
                        .disabled(!model.canUseSaved(saved))
                        .help(model.useSavedHelp(saved))
                    Button(SuggestionSheetText.dontUse) { model.forgetSaved(saved.id) }
                        .help(SuggestionSheetText.dontUseHelp(saved.target.itemID))
                }
                .controlSize(.small)
                .padding(.top, 6)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .help("\(saved.name)\nImported from a suggestion for \(saved.target.itemID)")
        }
    }
#endif
