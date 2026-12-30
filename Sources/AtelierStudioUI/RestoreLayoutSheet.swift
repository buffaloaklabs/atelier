#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// The layout files of the room that it does not list, one of which Restore lists again (decision 2094).
    struct RestoreLayoutSheet: View {
        let model: StudioModel
        let state: StudioModel.LayoutRestoreState
        @Environment(\.studioColors) private var colors

        private var layouts: [UnlistedLayout] { model.unlistedLayouts.layouts }

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 12) {
                    Text(LayoutDeletionText.sheetTitle)
                        .font(.headline)
                        .foregroundStyle(colors.text)
                        .accessibilityAddTraits(.isHeader)
                    callout(LayoutDeletionText.sheetNote)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(layouts) { row($0) }
                    }
                    if let more = LayoutDeletionText.unusable(model.unlistedLayouts.unusableCount) { callout(more) }
                    if let error = state.error {
                        Text(error)
                            .font(.callout)
                            .foregroundStyle(colors.hard)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } buttons: {
                Button("Cancel", role: .cancel) { model.dismissRestoreLayout() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(state.isSaving)
                Button("Restore") { Task { await model.restoreLayout() } }
                    .keyboardShortcut(.defaultAction)
                    .disabled(state.isSaving || !layouts.contains { $0.id == state.selection })
            }
            .frame(width: 420)
            .interactiveDismissDisabled(state.isSaving)
        }

        private func row(_ unlisted: UnlistedLayout) -> some View {
            let isSelected = unlisted.id == state.selection
            return HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(colors.secondaryText))
                VStack(alignment: .leading, spacing: 2) {
                    Text(unlisted.info.displayName).foregroundStyle(colors.text)
                    Text(LayoutDeletionText.detail(unlisted)).font(.caption).foregroundStyle(colors.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(
                isSelected ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear),
                in: RoundedRectangle(cornerRadius: 6)
            )
            .rowButton(isSelected: isSelected) { model.layoutRestore?.selection = unlisted.id }
            .disabled(state.isSaving)
        }

        private func callout(_ text: String) -> some View {
            Text(text)
                .font(.callout)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
#endif
