#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Every layout of the room as a thumbnail with its score, validity and profile; clicking one edits it. A designer or
    /// critique run's cards follow while its room is selected (decision 376).
    struct LayoutStrip: View {
        @Bindable var model: StudioModel
        @State private var pendingDeletion: String?

        static let height: CGFloat = 138
        /// The narrowest a card's thumbnail is drawn; cards widen from it so a whole number fill the strip.
        static let minimumCardWidth: CGFloat = 124
        static let spacing: CGFloat = 8
        /// The card's padding on each side, around its thumbnail.
        static let cardPadding: CGFloat = 5

        /// The thumbnail width at which a whole number of cards fill `width`, so paging by card never leaves one cut
        /// at either end.
        static func cardWidth(toFill width: CGFloat) -> CGFloat {
            let minimum = minimumCardWidth + 2 * cardPadding
            let count = max(1, ((width + spacing) / (minimum + spacing)).rounded(.down))
            return (width - spacing * (count - 1)) / count - 2 * cardPadding
        }

        var body: some View {
            GeometryReader { geometry in
                strip(cardWidth: LayoutStrip.cardWidth(toFill: geometry.size.width))
            }
            // Gutters outside the scroll view's clip, so no card shows a sliver at either end.
            .padding(.horizontal, 10)
            .frame(height: LayoutStrip.height)
            .background(.background.secondary)
            .confirmationDialog(
                "Delete the layout “\(pendingDeletion ?? "")”?", isPresented: deletionPresented,
                presenting: pendingDeletion
            ) { name in
                Button("Delete", role: .destructive) { Task { await model.deleteVariant(name) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The layout's file is removed from the room. Its history stays.")
            }
        }

        private func strip(cardWidth: CGFloat) -> some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: LayoutStrip.spacing) {
                        ForEach(model.variants) { variant in
                            LayoutCard(
                                width: cardWidth, variant: variant, thumbnail: model.thumbnails[variant.id],
                                isActive: variant.id == model.activeVariant,
                                isReference: variant.id == model.referenceVariant
                            )
                            .id(StudioModel.StripItem.variant(variant.id))
                            .onTapGesture { model.selectVariant(variant.id) }
                            .contextMenu {
                                Button("Use as Reference") { model.referenceVariant = variant.id }
                                    .disabled(variant.id == model.referenceVariant)
                                Button("Critique Layouts…") { model.openCritique() }
                                    .disabled(!model.canCritique)
                                Divider()
                                Button("Delete Layout…", role: .destructive) { pendingDeletion = variant.id }
                            }
                        }
                        // The run's calls, until each one's layout is listed above (decision 376).
                        if let run = model.designRun {
                            ForEach(model.runCards) { card in
                                RunCard(
                                    model: model, card: card, run: run, width: cardWidth,
                                    showsStop: card.id == model.stopCardID
                                )
                                .id(StudioModel.StripItem.runCard(card.id))
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 8)
                }
                // Cards stop at their edges, so none is left cut at the strip's ends.
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.automatic)
                // A run's layouts and cards come after every other layout, so while the selected room has a run
                // the strip shows the run rather than the active layout (decision 389).
                .onChange(of: model.variants.count, initial: true) { scrollToRunOrActive(proxy) }
                .onChange(of: model.runStripAnchor) { scrollToRunOrActive(proxy) }
                .onChange(of: model.activeVariant) { scrollToActive(proxy) }
            }
        }

        private func scrollToRunOrActive(_ proxy: ScrollViewProxy) {
            if let anchor = model.runStripAnchor {
                proxy.scrollTo(anchor, anchor: .leading)
            } else {
                scrollToActive(proxy)
            }
        }

        private func scrollToActive(_ proxy: ScrollViewProxy) {
            guard let active = model.activeVariant, model.variants.contains(where: { $0.id == active }) else { return }
            proxy.scrollTo(StudioModel.StripItem.variant(active), anchor: .leading)
        }

        private var deletionPresented: Binding<Bool> {
            Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } })
        }
    }

    /// One layout in the strip.
    private struct LayoutCard: View {
        let width: CGFloat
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
                    .frame(width: width, height: 74)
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
            .frame(width: width)
            .padding(LayoutStrip.cardPadding)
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
