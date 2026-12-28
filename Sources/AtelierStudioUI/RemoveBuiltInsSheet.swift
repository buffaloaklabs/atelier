#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Remove All… (decision 1888): what goes, what stays because a layout faces it, and what each layout loses, before
    /// anything is written. The answer goes through the built-in sheet's one write path.
    struct RemoveBuiltInsSheet: View {
        let model: StudioModel
        let state: StudioModel.BuiltInSheetState
        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(BuiltInText.removeAllSheetTitle)
                    .font(.headline)
                    .foregroundStyle(colors.text)
                    .accessibilityAddTraits(.isHeader)
                if let layouts = state.layouts {
                    plan(BuiltInChanges.removingAll(in: state.room, layouts: layouts), layouts: layouts)
                } else {
                    callout(BuiltInText.checking)
                    buttons(removed: [])
                }
            }
            .frame(width: 400)
            .padding(20)
            .task(id: state.layouts == nil) { await model.checkBuiltIns(nil) }
        }

        @ViewBuilder
        private func plan(
            _ all: (removed: [String], kept: [String]), layouts: [BuiltInChanges.NamedLayout]
        ) -> some View {
            if all.removed.isEmpty {
                callout(BuiltInText.nothingToRemove)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(BuiltInFinishes.rows(in: state.room)) { row in
                            if !row.featureIDs.allSatisfy(all.kept.contains) {
                                Text(row.title).font(.callout).foregroundStyle(colors.text)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let kept = BuiltInText.keeps(all.kept, facedBy: BuiltInChanges.facing(all.kept, layouts: layouts)) {
                callout(kept)
            }
            if !all.removed.isEmpty {
                if let strands = BuiltInText.strands(
                    BuiltInChanges.standing(on: all.removed, in: state.room, layouts: layouts),
                    count: all.removed.count)
                {
                    callout(strands)
                }
                callout(
                    BuiltInText.removeNote(
                        all.removed.compactMap(state.room.placedFeature), layoutCount: layouts.count))
            }
            if let refusal = state.refusal { callout(refusal) }
            buttons(removed: all.removed)
        }

        private func buttons(removed: [String]) -> some View {
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.closeBuiltInSheet() }
                    .keyboardShortcut(.cancelAction)
                if !removed.isEmpty {
                    // Not the default action: Return does not remove a room's worth of cabinets.
                    Button(BuiltInText.removeAllButton(removed.count), role: .destructive) {
                        Task { await model.saveBuiltIns(BuiltInChanges.removal(of: removed, in: state.room)) }
                    }
                    .disabled(!model.canEditBuiltIns)
                }
            }
            .disabled(model.isAnswering)
        }

        private func callout(_ text: String) -> some View {
            Text(text)
                .font(.callout)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
#endif
