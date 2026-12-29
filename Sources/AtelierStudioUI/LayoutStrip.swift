#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Every layout of the room as a thumbnail with its score, validity and profile; clicking one edits it. A designer or
    /// critique run's cards follow while its room is selected (decision 376).
    struct LayoutStrip: View {
        @Bindable var model: StudioModel
        @Environment(\.studioColors) private var colors

        static let height: CGFloat = 140
        /// What the strip grows by while a card carries its products: two lines of text and the card's spacing
        /// (decision 1234); it changes height only between drags.
        static let productsLineHeight: CGFloat = 32
        /// The narrowest a card's thumbnail is drawn; cards widen from it so a whole number fill the strip.
        static let minimumCardWidth: CGFloat = 124
        static let spacing: CGFloat = 8
        /// The card's padding on each side, around its thumbnail.
        static let cardPadding: CGFloat = 6

        /// The item last scrolled to, until the person scrolls.
        @State private var target: StudioModel.StripItem?

        /// How far the strip is scrolled, and its width.
        private struct Scrolled: Equatable {
            var offset: CGFloat
            var width: CGFloat
        }

        /// The item to put back at the leading edge once cards `cardWidth` wide change width (decision 1750): `target`,
        /// the one last scrolled to, else the one of `items` nearest that edge at `offset`; `nil` with none.
        static func leadingItem(
            of items: [StudioModel.StripItem], target: StudioModel.StripItem?, offset: CGFloat, cardWidth: CGFloat
        ) -> StudioModel.StripItem? {
            if let target, items.contains(target) { return target }
            guard !items.isEmpty else { return nil }
            let step = cardWidth + 2 * cardPadding + spacing
            return items[min(max(0, Int((offset / step).rounded())), items.count - 1)]
        }

        /// Every item of the strip, in order.
        private var items: [StudioModel.StripItem] {
            model.variants.map { .variant($0.id) }
                + (model.designRun == nil ? [] : model.runCards.map { .runCard($0.id) })
        }

        /// The thumbnail width at which a whole number of cards fill `width`, so paging by card never leaves one cut
        /// at either end.
        static func cardWidth(toFill width: CGFloat) -> CGFloat {
            let minimum = minimumCardWidth + 2 * cardPadding
            let count = max(1, ((width + spacing) / (minimum + spacing)).rounded(.down))
            return (width - spacing * (count - 1)) / count - 2 * cardPadding
        }

        var body: some View {
            HStack(spacing: 8) {
                GeometryReader { geometry in
                    strip(cardWidth: LayoutStrip.cardWidth(toFill: geometry.size.width))
                }
                // Outside the scroll view, so it is there however many layouts the room has (decision 1863).
                addButton
            }
            // Gutters outside the scroll view's clip, so no card shows a sliver at either end.
            .padding(.horizontal, 10)
            .frame(height: LayoutStrip.height + (model.stripHoldsProducts ? LayoutStrip.productsLineHeight : 0))
            .background(colors.toolbar)
            .confirmationDialog(
                LayoutDeletionText.question(model.pendingVariantDeletion.map { model.layoutName($0) } ?? ""),
                isPresented: deletionPresented,
                presenting: model.pendingVariantDeletion
            ) { name in
                Button("Delete", role: .destructive) { Task { await model.deleteVariant(name) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text(LayoutDeletionText.note)
            }
        }

        /// The +: New Layout…, and with a deleted layout's file in the room's folder a menu that offers it too (decision
        /// 2094).
        @ViewBuilder private var addButton: some View {
            if model.unlistedLayouts.layouts.isEmpty {
                Button("New Layout…", systemImage: "plus") { model.openNewLayout() }
                    .labelStyle(.iconOnly)
                    .disabled(!model.canAddLayout)
                    .help("Add a layout: a copy of this one, or an empty room")
            } else {
                Menu("Add a Layout", systemImage: "plus") {
                    Button("New Layout…") { model.openNewLayout() }
                    Button(LayoutDeletionText.restoreCommand) { model.openRestoreLayout() }
                }
                .labelStyle(.iconOnly)
                .fixedSize()
                .disabled(!model.canAddLayout)
                .help("Add a layout, or restore a deleted one")
            }
        }

        private func strip(cardWidth: CGFloat) -> some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    // With one card taller than the rest, their thumbnails stay in line. Not a lazy stack, which guesses
                    // the width of cards it has not drawn at their new width and stops the strip partway into one.
                    HStack(alignment: model.stripHoldsProducts ? .top : .center, spacing: LayoutStrip.spacing) {
                        ForEach(model.variants) { variant in
                            // No line where the strip has not made room for it yet, during a drag.
                            let productsCard =
                                model.stripHoldsProducts ? model.productsCard(forVariant: variant.id) : nil
                            LayoutCard(
                                width: cardWidth, variant: variant, name: model.layoutName(variant.id),
                                styleTag: variant.profileID.map(model.styleTag),
                                thumbnail: model.thumbnails[variant.id],
                                isActive: variant.id == model.activeVariant,
                                isReference: variant.id == model.referenceVariant, products: productsCard?.products,
                                openProducts: { if let productsCard { model.openCardProducts(productsCard.id) } }
                            )
                            .id(StudioModel.StripItem.variant(variant.id))
                            .rowButton(
                                isSelected: variant.id == model.activeVariant,
                                label: LayoutCard.accessibilityLabel(
                                    variant, name: model.layoutName(variant.id),
                                    isReference: variant.id == model.referenceVariant,
                                    products: productsCard?.products)
                            ) {
                                model.selectVariant(variant.id)
                            }
                            .accessibilityActions {
                                if let productsCard {
                                    Button("Open Products") { model.openCardProducts(productsCard.id) }
                                }
                            }
                            .contextMenu {
                                Button("Use as Reference") { model.referenceVariant = variant.id }
                                    .disabled(variant.id == model.referenceVariant)
                                Button("Duplicate Layout…") { model.openNewLayout(copying: variant.id) }
                                    .disabled(!model.canAddLayout)
                                Button("Rename Layout…") { model.openRenameLayout(variant.id) }
                                    .disabled(!model.canAddLayout)
                                Button("Critique Layouts…") { model.openCritique() }
                                    .disabled(!model.canCritique)
                                Divider()
                                let deletionBlock = model.deletionBlock(ofVariant: variant.id)
                                Button("Delete Layout…", role: .destructive) {
                                    model.pendingVariantDeletion = variant.id
                                }
                                .disabled(deletionBlock != nil)
                                .help(deletionBlock ?? "Move this layout to the Trash")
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
                .onChange(of: model.variants.count, initial: true) { old, new in
                    scroll(to: model.stripAnchor(countFrom: old, to: new), proxy)
                }
                // A run that ends leaves the strip where it is, its results in view (decisions 1235 and 1750).
                .onChange(of: model.runStripAnchor) {
                    if let anchor = model.stripRunAnchor { scroll(to: anchor, proxy) }
                }
                .onChange(of: model.activeVariant) { scrollToActive(proxy) }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { target = nil }
                }
                // The strip widens or narrows with the sidebar and the window; the card at its leading edge stays there,
                // whole (decisions 416 and 1750). The geometry changes once the cards have their new width.
                .onScrollGeometryChange(for: Scrolled.self) {
                    Scrolled(offset: $0.contentOffset.x, width: $0.containerSize.width)
                } action: { old, new in
                    guard old.width > 0, old.width != new.width else { return }
                    let item = LayoutStrip.leadingItem(
                        of: items, target: target, offset: old.offset,
                        cardWidth: LayoutStrip.cardWidth(toFill: old.width))
                    Task { @MainActor in if let item { scroll(to: item, proxy) } }
                }
            }
        }

        /// Scrolls to `anchor`, or to the active layout with none.
        private func scroll(to anchor: StudioModel.StripItem?, _ proxy: ScrollViewProxy) {
            if let anchor {
                target = anchor
                proxy.scrollTo(anchor, anchor: .leading)
            } else {
                scrollToActive(proxy)
            }
        }

        private func scrollToActive(_ proxy: ScrollViewProxy) {
            guard let active = model.activeVariant, model.variants.contains(where: { $0.id == active }) else { return }
            scroll(to: .variant(active), proxy)
        }

        private var deletionPresented: Binding<Bool> {
            Binding(
                get: { model.pendingVariantDeletion != nil }, set: { if !$0 { model.pendingVariantDeletion = nil } })
        }
    }

    /// One layout in the strip (decision 415): a card with its thumbnail, its name, the INVALID badge, the 14 pt ring of
    /// its findings and its score, its profile under the name, and REF on the reference's thumbnail.
    struct LayoutCard: View {
        let width: CGFloat
        let variant: StudioModel.VariantEntry
        /// What the layout is called.
        let name: String
        /// The layout's style as `StudioModel.styleTag` shows it; `nil` for none.
        var styleTag: String?
        let thumbnail: PlanScene?
        let isActive: Bool
        let isReference: Bool
        /// What the layout's products come to, when a design run saved it (decision 1234), and the click on that line.
        var products: String?
        var openProducts: () -> Void = {}

        /// The card as VoiceOver reads it: "good, score 0.91, reference".
        static func accessibilityLabel(
            _ variant: StudioModel.VariantEntry, name: String, isReference: Bool, products: String?
        ) -> String {
            [
                name, variant.isValid ? nil : "invalid", "score \(InspectorText.score(variant.softScore))",
                isReference ? "reference" : nil, products,
            ].compactMap { $0 }.joined(separator: ", ")
        }

        @Environment(\.studioColors) private var colors

        var body: some View {
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumbnail {
                            PlanCanvas(scene: thumbnail, detail: .thumbnail).accessibilityHidden(true)
                        } else {
                            colors.card
                        }
                    }
                    .frame(width: width, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    if isReference {
                        Text("REF")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.45)
                            .foregroundStyle(colors.secondaryText)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(colors.card, in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(colors.secondaryText, lineWidth: 1))
                            .padding(4)
                    }
                }
                Text(name)
                    .font(.system(size: 12, weight: isActive ? .semibold : .regular))
                    .foregroundStyle(colors.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                // The ring and score lead the second line, so a long name keeps the card's whole width.
                HStack(spacing: 4) {
                    ScoreRing(counts: variant.counts, diameter: 14, lineWidth: 3)
                    Text(InspectorText.score(variant.softScore))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isActive ? colors.text : colors.secondaryText)
                        .fixedSize()
                    if !variant.isValid {
                        Text("INVALID")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.45)
                            .foregroundStyle(colors.hard)
                            .padding(.horizontal, 3)
                            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(colors.hard, lineWidth: 1))
                            .fixedSize()
                    }
                    if let styleTag {
                        Text(styleTag)
                            .font(.system(size: 11))
                            .foregroundStyle(colors.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                if let products { CardProductsLine(text: products, open: openProducts) }
            }
            .frame(width: width)
            .padding(LayoutStrip.cardPadding)
            .background(colors.card, in: RoundedRectangle(cornerRadius: 9))
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isActive ? colors.accent : colors.border, lineWidth: isActive ? 2 : 1)
            )
            .contentShape(Rectangle())
            .help(variant.problem ?? name)
        }
    }
#endif
