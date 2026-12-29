#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// One row of the product plan (decision 1233): the items it furnishes, then the product proposed for them with its
    /// alternates, the piece they already have, or why nothing is proposed, with Resize to Fit It when a near miss may
    /// be resized to. Every word is formatted by code from the plan; the buttons are the only things that act.
    struct ProductRow: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let state: StudioModel.ProductsState
        let row: ProductPlanRow

        var body: some View {
            Card(padding: 12) {
                VStack(alignment: .leading, spacing: 10) {
                    ProductRowHeading(model: model, row: row, isSelected: isSelected)
                    switch row.content {
                    case .proposal(let proposal): proposalContent(proposal)
                    case .piece(let pieceID, let piece): pieceContent(pieceID, piece)
                    case .gap(let gap): gapContent(gap)
                    }
                    ForEach(row.inactivePins, id: \.itemID) { inactivePin($0) }
                    if !row.sizeUnknown.isEmpty { sizeUnknownHeading }
                }
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(colors.accent, lineWidth: 2)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { model.selectProductRow(row.id) }
            .accessibilityElement(children: .contain)
        }

        private var isSelected: Bool { state.selectedRowID == row.id }

        // MARK: A proposal

        @ViewBuilder private func proposalContent(_ proposal: ProductProposal) -> some View {
            product(proposal.chosen, isOutOfDate: proposal.isOutOfDate) {
                if proposal.isPinned {
                    Button("Unpin") { model.unpinProduct(row: row.id) }
                        .disabled(state.awaitsPlan)
                        .help(waiting ?? "Let the best-ranked product that fits be proposed again")
                } else {
                    pinButton(proposal.chosen.product)
                }
            }
            if !proposal.alternates.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Also fits").font(.caption).foregroundStyle(.secondary)
                    ForEach(proposal.alternates) { alternate($0) }
                }
            }
        }

        /// An alternate: one line, which a click opens into the product's own details and buttons.
        @ViewBuilder private func alternate(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            let key = StudioModel.ProductsState.alternateKey(row: row.id, product: product.id)
            let isExpanded = state.expanded.contains(key)
            VStack(alignment: .leading, spacing: 8) {
                DisclosureLine(isExpanded: isExpanded) {
                    model.toggleProductAlternate(product.id, row: row.id)
                } label: {
                    Text(product.name).fontWeight(isExpanded ? .semibold : nil)
                        .lineLimit(isExpanded ? nil : 1).truncationMode(.tail)
                    Spacer(minLength: 8)
                    if !isExpanded {
                        Text(SuggestionText.price(product, outOfDate: state.outOfDate.contains(product.id)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                if isExpanded {
                    self.product(candidate, isOutOfDate: state.outOfDate.contains(product.id), showsName: false) {
                        pinButton(product)
                    }
                }
            }
        }

        /// A product that fits the row's items, with its verdict and its buttons; `pin` is Pin or Unpin.
        private func product(
            _ candidate: SuggestionCandidate, isOutOfDate: Bool, showsName: Bool = true,
            @ViewBuilder pin: () -> some View
        ) -> some View {
            let product = candidate.product
            let pin = pin()
            let isImporting = model.isImportingProduct(product.id, row: row.id)
            return details(candidate, itemSize: row.itemSize, isOutOfDate: isOutOfDate, showsName: showsName) {
                if let fit = candidate.fit {
                    Text(PieceFitText.verdict(fit)).foregroundStyle(PiecePicker.color(fit.verdict, colors: colors))
                }
                HStack(spacing: 6) {
                    Button(isImporting ? "Importing" : "Import") { model.importProduct(product.id, row: row.id) }
                        .disabled(model.listingServices == nil || state.awaitsPlan || isImporting)
                        .help(
                            model.listingServices == nil
                                ? "Not available in this build"
                                : isImporting
                                    ? "Its import is under way, in the sidebar"
                                    : waiting ?? SuggestionSheetText.importHelp(for: itemNames))
                    pin
                    DismissProductButton(model: model, state: state, productID: product.id)
                    OpenProductPageButton(product: product)
                }
                .controlSize(.small)
                .padding(.top, 3)
            }
        }

        private func pinButton(_ product: SuggestionProduct) -> some View {
            Button("Pin") { model.pinProduct(product.id, row: row.id) }
                .disabled(state.awaitsPlan)
                .help(waiting ?? "Keep this product for \(itemNames) while it is listed and fits")
        }

        private func details(
            _ candidate: SuggestionCandidate, itemSize: ItemSize?, isOutOfDate: Bool, showsName: Bool = true,
            isNearest: Bool = false, @ViewBuilder actions: () -> some View
        ) -> some View {
            SuggestionProductRow(
                candidate: candidate, itemSize: itemSize,
                context: state.rowContext(candidate.product.id, isOutOfDate: isOutOfDate),
                cache: model.suggestionThumbnails, request: state.thumbnails[candidate.product.id], compact: true,
                showsName: showsName, isNearest: isNearest, actions: actions)
        }

        // MARK: A piece

        @ViewBuilder private func pieceContent(_ pieceID: String, _ piece: Piece?) -> some View {
            if let piece {
                HStack(alignment: .top, spacing: 12) {
                    PieceThumbnailView(
                        kind: piece.kind, thumbnail: model.pieceThumbnails.thumbnail(for: piece.id),
                        side: SuggestionThumbnail.side)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(piece.name).font(.headline)
                        if let maker = piece.maker { Text(maker).foregroundStyle(.secondary) }
                        Text(piece.price?.words ?? "No price").monospacedDigit()
                        Text(SuggestionText.size(piece.size)).monospacedDigit().foregroundStyle(.secondary)
                        if let origin = piece.suggestedFrom,
                            let credit = model.suggestionCredit(forSource: origin.source)
                        {
                            Text(credit).font(.caption).foregroundStyle(.secondary)
                        }
                        Label("Your piece", systemImage: "checkmark").foregroundStyle(colors.done)
                    }
                    Spacer(minLength: 0)
                }
                .task(id: piece) { await model.loadPieceThumbnail(piece) }
            } else {
                Text("The house's catalog no longer has the piece \(pieceID).")
                    .foregroundStyle(colors.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        // MARK: A gap

        @ViewBuilder private func gapContent(_ gap: ProductPlanGap) -> some View {
            Text(
                ProductPlanText.gap(gap, row: row, readsSizes: model.readsSizes(inRow: row.id))
            )
            .fixedSize(horizontal: false, vertical: true)
            if case .noneWithinTolerance(let nearest) = gap {
                details(
                    nearest, itemSize: row.itemSize, isOutOfDate: state.outOfDate.contains(nearest.product.id),
                    isNearest: true
                ) {
                    resize
                    HStack(spacing: 6) {
                        Button(ProductPlanText.resizeButton) {
                            Task { await model.resizeToProduct(row: row.id) }
                        }
                        .disabled(!isResizeOffered || state.awaitsPlan)
                        .help(
                            isResizeOffered
                                ? waiting ?? "Change the size of \(itemNames) in the layout, as one step to undo"
                                : "The layout's rules do not allow it")
                        DismissProductButton(model: model, state: state, productID: nearest.product.id)
                        OpenProductPageButton(product: nearest.product)
                    }
                    .controlSize(.small)
                    .padding(.top, 3)
                }
            }
        }

        private var isResizeOffered: Bool {
            if case .offered? = row.resize { true } else { false }
        }

        @ViewBuilder private var resize: some View {
            switch row.resize {
            case .offered(_, let size, let delta):
                Text(ProductPlanText.resizeOffer(size: size, delta: delta)).monospacedDigit()
            case .refused(let reason):
                Text(ProductPlanText.resizeRefused(reason)).foregroundStyle(colors.soft)
            case nil:
                EmptyView()
            }
        }

        // MARK: Pins with no effect

        /// A pin that has no effect now, why, and Unpin, which clears it alone (decision 1487).
        private func inactivePin(_ pin: InactivePin) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(ProductPlanText.inactivePin(pin), systemImage: "pin.slash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Unpin") { model.unpinProduct(item: pin.itemID, row: row.id) }
                    .controlSize(.small)
                    .disabled(state.awaitsPlan)
                    .help(waiting ?? "Forget this pin on \(pin.itemID)")
            }
        }

        // MARK: Size unknown

        /// "Size unknown (3)", which opens the products under the row, and, while it is closed, how many are being
        /// read.
        @ViewBuilder private var sizeUnknownHeading: some View {
            let isShown = state.shownSizeUnknown.contains(row.id)
            VStack(alignment: .leading, spacing: 6) {
                DisclosureLine(isExpanded: isShown) {
                    model.toggleProductSizeUnknown(row: row.id)
                } label: {
                    Text(SuggestionText.sizeUnknownHeading(row.sizeUnknown.count))
                    Spacer(minLength: 0)
                }
                if !isShown, let finding = SuggestionSheetText.findingSizes(model.sizesBeingFound(inRow: row.id)) {
                    FindingSizesRow(words: finding).font(.callout)
                }
            }
        }

        // MARK: Words

        private var itemNames: String { PieceFitText.list(row.itemIDs) }

        /// Why the row's buttons are off while a plan is being built for a change; `nil` once it has landed.
        private var waiting: String? { state.awaitsPlan ? ProductPlanText.awaitsPlan : nil }
    }

    /// The row's items, a button that selects them on the plan, as a click anywhere else on the row does.
    struct ProductRowHeading: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let row: ProductPlanRow
        let isSelected: Bool

        var body: some View {
            Button {
                model.selectProductRow(row.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.itemIDs.joined(separator: ", "))
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(colors.text)
                        if let count = ProductPlanText.count(row) {
                            Text(count).monospacedDigit().foregroundStyle(colors.text)
                        }
                        Spacer(minLength: 8)
                        if case .proposal(let proposal) = row.content, proposal.isPinned {
                            Label("Pinned", systemImage: "pin.fill").font(.caption).foregroundStyle(colors.accent)
                        }
                    }
                    Text("\(InspectorText.kind(row.kind)) · \(SuggestionText.size(row.itemSize))")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select on the plan")
            .accessibilityAddTraits(isSelected ? [.isHeader, .isSelected] : .isHeader)
        }
    }

    /// A product of the row's kind whose size is unknown, under the row (decision 980): as Suggest… lists it, with Read
    /// Size from Page.
    struct ProductSizeUnknownRow: View {
        let model: StudioModel
        let state: StudioModel.ProductsState
        let row: ProductPlanRow
        let candidate: SuggestionCandidate

        var body: some View {
            let product = candidate.product
            SuggestionProductRow(
                candidate: candidate, itemSize: nil,
                context: state.rowContext(product.id, isOutOfDate: state.outOfDate.contains(product.id)),
                cache: model.suggestionThumbnails, request: state.thumbnails[product.id], compact: true
            ) {
                SizeReadStatus(read: model.sizeReads[product.id])
                HStack(spacing: 6) {
                    ReadProductSizeButton(model: model, productID: product.id, itemID: row.id)
                    DismissProductButton(model: model, state: state, productID: product.id)
                    OpenProductPageButton(product: product)
                }
                .controlSize(.small)
                .padding(.top, 3)
            }
        }
    }

    /// Not Interested: the product hidden under the layout's profile, as Suggest…'s Not Interested hides it.
    private struct DismissProductButton: View {
        let model: StudioModel
        let state: StudioModel.ProductsState
        let productID: String

        var body: some View {
            Button("Not Interested") { model.dismissProduct(productID) }
                .disabled(state.awaitsPlan)
                .help(
                    state.awaitsPlan
                        ? ProductPlanText.awaitsPlan
                        : state.profile.map { "Hide this product for \(PieceStyleText.title(of: $0, starts: false))" }
                            ?? "Hide this product")
        }
    }

    /// A line that opens and closes what is under it, with a chevron.
    private struct DisclosureLine<Content: View>: View {
        let isExpanded: Bool
        let action: () -> Void
        @ViewBuilder let label: Content

        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                        .accessibilityHidden(true)
                    label
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        }
    }
#endif
