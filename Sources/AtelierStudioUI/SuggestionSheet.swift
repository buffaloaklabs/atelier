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
                Divider()
                HStack {
                    Text(
                        SuggestionSheetText.footer(
                            sources: (state.candidates + state.sizeUnknown).flatMap {
                                $0.product.sources.map(\.source)
                            },
                            credits: state.footerCredits, uncredited: state.uncredited)
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Close") { model.closeSuggestions() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(18)
            .frame(width: 620, height: 700)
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
                if let line = SuggestionSheetText.piecesStyleLine(state.piecesProfile?.title) {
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
                    Toggle(
                        "Show expired",
                        isOn: Binding(
                            get: { state.showExpired }, set: { model.setSuggestionFilters(showExpired: $0) })
                    )
                    .help("Include products whose source's terms have ended their listing, marked as expired")
                }
                .toggleStyle(.checkbox)
                if let problem = state.budgetProblem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                }
            }
        }

        @ViewBuilder private var list: some View {
            let finding = SuggestionSheetText.findingSizes(model.sizesBeingFound)
            if let problem = state.problem {
                Text(problem).foregroundStyle(colors.hard).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.isLoading {
                Text("Reading the index…").foregroundStyle(.secondary)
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
                            findingRow(finding)
                            Divider()
                        }
                        let hidden = SuggestionText.hidden(state.hidden, includingSizeUnknown: false)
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

        private func findingRow(_ words: String) -> some View {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(words).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 10)
            .accessibilityElement(children: .combine)
        }

        private func row(_ candidate: SuggestionCandidate) -> some View {
            withThumbnail(candidate.product) { details(candidate) }
        }

        /// A row: the product's thumbnail beside its details (decision 1013).
        private func withThumbnail(
            _ product: SuggestionProduct, @ViewBuilder details: () -> some View
        ) -> some View {
            HStack(alignment: .top, spacing: 12) {
                SuggestionThumbnail(
                    cache: model.suggestionThumbnails, request: state.thumbnails[product.id], name: product.name)
                details()
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
        }

        private func details(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            return VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(product.name).font(.headline)
                    if let maker = product.maker {
                        Text(maker).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(SuggestionText.price(product, expired: state.expired.contains(product.id))).monospacedDigit()
                        .foregroundStyle(
                            state.expired.contains(product.id) ? .secondary : .primary)
                }
                if state.expired.contains(product.id),
                    let note = SuggestionAttribution.expiredNote(product, now: state.now)
                {
                    Text(note).font(.caption).foregroundStyle(colors.soft)
                }
                Text(
                    "\(SuggestionText.size(candidate)) · \(SuggestionText.difference(candidate, item: state.item.size))"
                )
                .monospacedDigit()
                if let chosen = SuggestionText.sizeChoice(candidate) {
                    // The size chosen of a product sold in several (decision 1141).
                    Label(chosen, systemImage: "square.resize").font(.caption).foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let read = SuggestionText.pageSize(candidate) {
                    Label(read, systemImage: "doc.text.magnifyingglass").font(.caption).foregroundStyle(.secondary)
                }
                Text(SuggestionText.why(candidate, profile: state.profile))
                    .foregroundStyle(.secondary)
                if let credits = state.credits[product.id], !credits.isEmpty {
                    Text(credits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text(SuggestionSheetText.fit(candidate, checking: state.isChecking))
                        .foregroundStyle(fitStyle(candidate))
                    Spacer()
                    Button("Not Interested") { model.dismissSuggestion(product.id) }
                        .help(
                            state.profile.map { "Hide this product for \($0.title)" } ?? "Hide this product")
                    Button("Open Page") {
                        if let url = URL(string: product.pageURL) { NSWorkspace.shared.open(url) }
                    }
                    .help(product.pageURL)
                    Button("Import") { model.importSuggestion(product.id) }
                        .disabled(model.listingServices == nil)
                        .help(
                            model.listingServices == nil
                                ? "Not available in this build"
                                : "Import its page, then use the piece for \(state.item.id)")
                }
                .controlSize(.small)
            }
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
                        if model.isAutoReadingSizes {
                            Label(SuggestionAutoSizeRead.readingLine, systemImage: "ruler")
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle(
                            SuggestionAutoSizeRead.settingLabel,
                            isOn: Binding(get: { model.autoReadsSizes }, set: { model.setAutoReadsSizes($0) })
                        )
                        .toggleStyle(.checkbox)
                        .help(SuggestionAutoSizeRead.settingHelp)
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
            withThumbnail(candidate.product) { unknownDetails(candidate) }
        }

        private func unknownDetails(_ candidate: SuggestionCandidate) -> some View {
            let product = candidate.product
            let read = model.sizeReads[product.id]
            return VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(product.name).font(.headline)
                    if let maker = product.maker {
                        Text(maker).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(SuggestionText.price(product, expired: state.expired.contains(product.id))).monospacedDigit()
                        .foregroundStyle(state.expired.contains(product.id) ? .secondary : .primary)
                }
                Text(SuggestionText.pageSize(candidate) ?? SuggestionText.size(candidate))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(SuggestionText.why(candidate, profile: state.profile))
                    .foregroundStyle(.secondary)
                if let credits = state.credits[product.id], !credits.isEmpty {
                    Text(credits.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    readStatus(read)
                    Spacer()
                    Button("Not Interested") { model.dismissSuggestion(product.id) }
                        .help(
                            state.profile.map { "Hide this product for \($0.title)" } ?? "Hide this product")
                    Button("Open Page") {
                        if let url = URL(string: product.pageURL) { NSWorkspace.shared.open(url) }
                    }
                    .help(product.pageURL)
                    Button(read?.isFailed == true ? "Try Again" : "Read Size from Page") {
                        model.readSuggestionSize(product.id)
                    }
                    .disabled(!model.canReadSize(product.id))
                    .help(
                        model.listingServices == nil
                            ? "Not available in this build"
                            : "Read this product's size from its page, then check it for \(state.item.id)")
                }
                .controlSize(.small)
            }
        }

        /// A read's progress or failure, in an import row's words (decision 982).
        @ViewBuilder private func readStatus(_ read: SuggestionSizeRead?) -> some View {
            if let read {
                switch read.status {
                case .failed(let hint, let reason):
                    Label(hint, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.hard)
                        .help(reason)
                        .accessibilityLabel(
                            ImportRowText.accessibilityLabel(name: read.name, status: read.status, detail: reason))
                default:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text(ImportRowText.hint(read.status) ?? SuggestionSizeRead.reading)
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text("Fit not checked").foregroundStyle(.secondary)
            }
        }

        private func fitStyle(_ candidate: SuggestionCandidate) -> AnyShapeStyle {
            guard let fit = candidate.fit else { return AnyShapeStyle(.secondary) }
            return AnyShapeStyle(PiecePicker.color(fit.verdict, colors: colors))
        }
    }
#endif
