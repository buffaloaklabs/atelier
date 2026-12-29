#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Suggest… (decision 872): products from the suggestion index for one item, best first, each with its size
    /// against the item's, its price, why it ranks there, whether it fits the layout, and Import, Open Page and Not
    /// Interested; under them, the products whose size is unknown, each with Read Size from Page (decisions 980 to
    /// 982). Every word is formatted by code from the index and Core's numbers.
    struct SuggestionSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.SuggestionSheetState
        @State private var budgetText = ""

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                header
                controls
                Divider()
                list
                Divider()
                sizeUnknownSection
                NotInterestedLine(
                    products: state.dismissed, profile: state.profile, outOfDate: state.outOfDate,
                    credits: state.credits, thumbnails: state.thumbnails, cache: model.suggestionThumbnails,
                    isShown: Binding(get: { state.showsDismissed }, set: { model.setDismissedShown($0) }),
                    showAgain: { model.showSuggestionAgain($0) })
                Divider()
                HStack {
                    if let footer = SuggestionSheetText.footer(
                        sources: state.sourceNames, credits: state.footerCredits, uncredited: state.uncredited)
                    {
                        Text(footer)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Close") { model.closeSuggestions() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(18)
            .frame(width: 620)
            .sheetHeight(700)
            .onAppear { budgetText = state.budgetText }
        }

        private var header: some View {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(SuggestionSheetText.title(itemID: state.item.id)).font(.title3.weight(.semibold))
                    if state.isLoading || state.isChecking { ProgressView().controlSize(.small) }
                    Spacer()
                }
                Text(SuggestionSheetText.subtitle(item: state.item, profile: state.profile))
                    .foregroundStyle(.secondary)
                if let line = SuggestionSheetText.piecesStyleLine(state.piecesProfile) {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                }
            }
        }

        private var controls: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("Budget")
                    TextField("None", text: $budgetText)
                        .frame(width: 110)
                        .onSubmit { model.setSuggestionBudget(budgetText) }
                        .accessibilityLabel("Budget in dollars")
                    Text("USD").foregroundStyle(.secondary)
                    Button("Set") { model.setSuggestionBudget(budgetText) }
                        .controlSize(.small)
                    Spacer()
                    Toggle(
                        "Show off-style",
                        isOn: Binding(
                            get: { state.showOffStyle }, set: { model.setSuggestionFilters(showOffStyle: $0) })
                    )
                    .disabled(state.profile == nil)
                }
                .toggleStyle(.checkbox)
                if let problem = state.budgetProblem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                }
                if let line = state.outOfDateLine { OutOfDateLine(words: line) }
                if let problem = state.choiceProblem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                }
            }
        }

        @ViewBuilder private var list: some View {
            let finding = SuggestionSheetText.findingSizes(model.sizesBeingFound)
            if let problem = state.problem {
                Text(problem).foregroundStyle(colors.hard).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.isLoading {
                Text(SuggestionSheetText.loading).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.candidates.isEmpty, finding == nil {
                Text(SuggestionText.empty(state.hidden, kind: state.item.kind, includingSizeUnknown: false))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.candidates) { candidate in
                            row(candidate)
                            Divider()
                        }
                        // While sizes are read from pages, the list's last row, or its only one (decision 1144).
                        if let finding {
                            FindingSizesRow(words: finding).padding(.vertical, 10)
                            Divider()
                        }
                        let hidden = SuggestionText.hidden(
                            state.hidden, includingSizeUnknown: false, includingDismissed: false)
                        if !hidden.isEmpty {
                            Text("Hidden: \(hidden).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 8)
                        }
                    }
                }
            }
        }

        private func row(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            return SuggestionProductRow(
                candidate: candidate, itemSize: state.item.size, context: context(product),
                cache: model.suggestionThumbnails, request: state.thumbnails[product.id]
            ) {
                HStack {
                    Text(SuggestionSheetText.fit(candidate, checking: state.isChecking))
                        .foregroundStyle(fitStyle(candidate))
                    Spacer()
                    notInterested(product)
                    OpenProductPageButton(product: product)
                    Button("Import") { model.importSuggestion(product.id) }
                        .disabled(model.listingServices == nil)
                        .help(
                            model.listingServices == nil
                                ? "Not available in this build"
                                : SuggestionSheetText.importHelp(for: state.item.id))
                }
                .controlSize(.small)
            }
            .padding(.vertical, 8)
        }

        private func context(_ product: SuggestionProduct) -> SuggestionRowContext {
            SuggestionRowContext(
                profile: state.profile, isOutOfDate: state.outOfDate.contains(product.id), now: state.now,
                credits: state.credits[product.id] ?? [])
        }

        private func notInterested(_ product: SuggestionProduct) -> some View {
            Button("Not Interested") { model.dismissSuggestion(product.id) }
                .help(
                    state.profile.map { "Hide this product for \(PieceStyleText.title(of: $0, starts: false))" }
                        ?? "Hide this product")
        }

        // MARK: Size unknown (decisions 980 to 982)

        @ViewBuilder private var sizeUnknownSection: some View {
            let count = state.sizeUnknown.count
            VStack(alignment: .leading, spacing: 6) {
                if count > 0 {
                    DisclosureGroup(
                        isExpanded: Binding(
                            get: { state.showsSizeUnknown }, set: { model.setSizeUnknownShown($0) })
                    ) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(SuggestionText.sizeUnknownNote).font(.caption).foregroundStyle(.secondary)
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 0) {
                                    ForEach(state.sizeUnknown) { candidate in
                                        unknownRow(candidate)
                                        Divider()
                                    }
                                }
                            }
                            .frame(maxHeight: 210)
                        }
                        .padding(.top, 4)
                    } label: {
                        Text(SuggestionText.sizeUnknownHeading(count)).font(.headline)
                    }
                }
                if !state.showsSizeUnknown || count == 0, !state.isLoading, state.problem == nil {
                    Text(SuggestionText.sizeUnknownHidden(count, kind: state.item.kind))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if count > 0, model.listingServices != nil {
                    // Reading sizes on its own, and the setting that turns it off (decision 1130).
                    HStack(alignment: .firstTextBaseline) {
                        AutoSizeReadLine(model: model)
                        Spacer()
                        AutoSizeReadToggle(model: model)
                    }
                    .font(.caption)
                }
                if let problem = state.pageSizesProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.caption)
                        .foregroundStyle(colors.soft)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let message = state.sizeReadMessage {
                    Label(message, systemImage: "ruler").font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        private func unknownRow(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            return SuggestionProductRow(
                candidate: candidate, itemSize: nil, context: context(product),
                cache: model.suggestionThumbnails, request: state.thumbnails[product.id]
            ) {
                HStack {
                    SizeReadStatus(read: model.sizeReads[product.id])
                    Spacer()
                    notInterested(product)
                    OpenProductPageButton(product: product)
                    ReadProductSizeButton(model: model, productID: product.id, itemID: state.item.id)
                }
                .controlSize(.small)
            }
            .padding(.vertical, 8)
        }

        private func fitStyle(_ candidate: SuggestionCandidate) -> AnyShapeStyle {
            guard let fit = candidate.fit else { return AnyShapeStyle(.secondary) }
            return AnyShapeStyle(PiecePicker.color(fit.verdict, colors: colors))
        }
    }
#endif
