#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI

    /// Suggest… (decision 872): products from the suggestion index for one item, best first, each with its size
    /// against the item's, its price, why it ranks there, whether it fits the layout, and Import, Open Page and Not
    /// Interested. Every word is formatted by code from the index and Core's numbers.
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
                HStack {
                    Text(
                        SuggestionSheetText.footer(
                            sources: state.candidates.flatMap { $0.product.sources.map(\.source) },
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
            .frame(width: 620, height: 640)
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
                        "Size unknown",
                        isOn: Binding(
                            get: { state.includeSizeUnknown },
                            set: { model.setSuggestionFilters(includeSizeUnknown: $0) })
                    )
                    .help("Include products whose size is unknown or read doubtfully")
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
            if let problem = state.problem {
                Text(problem).foregroundStyle(colors.hard).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.isLoading {
                Text("Reading the index…").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state.candidates.isEmpty {
                Text(SuggestionText.empty(state.hidden, kind: state.item.kind))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.candidates) { candidate in
                            row(candidate)
                            Divider()
                        }
                        let hidden = SuggestionText.hidden(state.hidden)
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
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
        }

        private func fitStyle(_ candidate: SuggestionCandidate) -> AnyShapeStyle {
            guard let fit = candidate.fit else { return AnyShapeStyle(.secondary) }
            return AnyShapeStyle(PiecePicker.color(fit.verdict, colors: colors))
        }
    }
#endif
