#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Every layout of the room as a thumbnail with its score, validity and profile; clicking one edits it.
    struct LayoutStrip: View {
        @Bindable var model: StudioModel
        @State private var pendingDeletion: String?

        static let height: CGFloat = 138

        var body: some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(model.variants) { variant in
                            LayoutCard(
                                variant: variant, thumbnail: model.thumbnails[variant.id],
                                isActive: variant.id == model.activeVariant,
                                isReference: variant.id == model.referenceVariant
                            )
                            .id(variant.id)
                            .onTapGesture { model.selectVariant(variant.id) }
                            .contextMenu {
                                Button("Use as Reference") { model.referenceVariant = variant.id }
                                    .disabled(variant.id == model.referenceVariant)
                                Divider()
                                Button("Delete Layout…", role: .destructive) { pendingDeletion = variant.id }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 8)
                }
                // Cards stop at their edges, so none is left cut at the strip's ends.
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.automatic)
                .onChange(of: model.variants.count, initial: true) { scrollToActive(proxy) }
                .onChange(of: model.activeVariant) { scrollToActive(proxy) }
            }
            .frame(height: LayoutStrip.height)
            .background(.background.secondary)
            .confirmationDialog(
                "Delete the layout “\(pendingDeletion ?? "")”?", isPresented: deletionPresented,
                presenting: pendingDeletion
            ) { name in
                Button("Delete", role: .destructive) { model.deleteVariant(name) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The layout's file is removed from the room. Its history stays.")
            }
        }

        private func scrollToActive(_ proxy: ScrollViewProxy) {
            guard let active = model.activeVariant, model.variants.contains(where: { $0.id == active }) else { return }
            proxy.scrollTo(active, anchor: .leading)
        }

        private var deletionPresented: Binding<Bool> {
            Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
        }
    }

    /// One layout in the strip.
    private struct LayoutCard: View {
        let variant: StudioModel.VariantEntry
        let thumbnail: PlanScene?
        let isActive: Bool
        let isReference: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumbnail {
                            PlanCanvas(scene: thumbnail, detail: .thumbnail)
                        } else {
                            Color(nsColor: .textBackgroundColor)
                        }
                    }
                    .frame(width: 124, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    if isReference {
                        Text("REF")
                            .font(.system(size: 8, weight: .bold))
                            .padding(.horizontal, 3)
                            .background(.secondary.opacity(0.25), in: RoundedRectangle(cornerRadius: 2))
                            .padding(3)
                    }
                }
                Text(variant.id)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(InspectorText.score(variant.softScore))
                        .font(.caption.monospacedDigit())
                    if !variant.isValid {
                        Text("INVALID")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.red)
                    }
                    if let profile = variant.profileID {
                        Text(profile)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 124)
            .padding(5)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(isActive ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(isActive ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: 1)
            )
            .contentShape(Rectangle())
            .help(variant.problem ?? variant.id)
        }
    }
#endif
