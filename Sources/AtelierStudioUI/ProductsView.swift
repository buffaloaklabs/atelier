#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The Products mode, beside the edited plan where the reference stands (decision 1233): the layout's real
    /// products, one row per item or group, under their total and the room's budget, over the sources' credits. The
    /// rows alone scroll, so the total and every credit stay on screen.
    struct ProductsView: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let state: StudioModel.ProductsState

        static let width: (minimum: CGFloat, maximum: CGFloat) = (380, 480)

        var body: some View {
            VStack(spacing: 0) {
                ProductsHeader(model: model, state: state)
                Rectangle().fill(colors.border).frame(height: 1)
                rows.frame(maxWidth: .infinity, maxHeight: .infinity)
                Rectangle().fill(colors.border).frame(height: 1)
                ProductsFooter(model: model, state: state)
            }
            .background(colors.inspector)
        }

        @ViewBuilder private var rows: some View {
            if let plan = state.plan {
                ScrollViewReader { proxy in
                    ScrollView {
                        // Lazy, the size-unknown products included: a kind may have hundreds.
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if plan.rows.isEmpty {
                                Text(ProductPlanText.empty).foregroundStyle(.secondary)
                            }
                            ForEach(plan.rows) { row in
                                ProductRow(model: model, state: state, row: row)
                                if state.shownSizeUnknown.contains(row.id), !row.sizeUnknown.isEmpty {
                                    sizeUnknown(row)
                                }
                            }
                            if let words = ProductPlanText.notCovered(plan) {
                                Text(words)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(12)
                    }
                    .onChange(of: state.revealedRowID, initial: true) {
                        if let row = state.revealedRowID { proxy.scrollTo(row, anchor: .top) }
                    }
                }
            } else if let problem = state.problem {
                Text(problem).foregroundStyle(colors.hard).padding(24)
            } else {
                ProgressView("Finding products for \(model.layoutName(state.variant))…")
            }
        }

        @ViewBuilder private func sizeUnknown(_ row: ProductPlanRow) -> some View {
            Text(SuggestionText.sizeUnknownNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 24)
            ForEach(row.sizeUnknown) { candidate in
                ProductSizeUnknownRow(model: model, state: state, row: row, candidate: candidate)
                    .padding(.leading, 24)
            }
            // The item's last row while its sizes are read (decision 1144).
            if let finding = SuggestionSheetText.findingSizes(model.sizesBeingFound(inRow: row.id)) {
                FindingSizesRow(words: finding).padding(.leading, 24)
            }
        }
    }

    /// The total in large type with how many items it covers, what it leaves out, the room's budget, and Import All.
    struct ProductsHeader: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let state: StudioModel.ProductsState
        @State private var budgetText = ""
        @FocusState private var isBudgetFocused: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading("Products") {
                    if state.isBuilding { ProgressView().controlSize(.small) }
                    Button("Done") { model.leaveProducts() }
                        .controlSize(.small)
                        .help("Return to editing \(model.layoutName(state.variant))")
                }
                if let plan = state.plan {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ProductPlanText.total(plan.total))
                            .font(.system(size: 28, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(colors.text)
                        Text(ProductPlanText.coverage(plan)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Import All…") { model.askToImportAll() }
                            .disabled(model.listingServices == nil || model.importAllCount == 0)
                            .help(importAllHelp)
                    }
                    Button {
                        model.startProductPreview()
                    } label: {
                        Label(ProductPreviewText.button, systemImage: "cube")
                    }
                    .disabled(!model.canPreviewProducts)
                    .help(previewHelp)
                    let notes = ProductPlanText.totalNotes(plan.total)
                    if !notes.isEmpty {
                        Text(notes.joined(separator: " "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let line = state.outOfDateLine { OutOfDateLine(words: line) }
                budget
                if let line = SuggestionSheetText.piecesStyleLine(state.piecesProfile) {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem = state.choiceProblem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // With no plan the problem stands in the rows' place.
                if state.plan != nil, let problem = state.problem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .onAppear { budgetText = state.roomBudgetText }
            .onChange(of: state.roomBudgetText) { budgetText = state.roomBudgetText }
            .onChange(of: state.variant) { budgetText = state.roomBudgetText }
            // While the budget is typed, the Edit menu's Undo and Redo go to its text (decision 259); once Products
            // closes there is no state to mark, so they reach the layout again.
            .onChange(of: isBudgetFocused) { model.products?.isEditingBudget = isBudgetFocused }
            .confirmationDialog(
                ProductPlanText.importAllQuestion(state.importAllAskedCount), isPresented: asksToImportAll,
                presenting: state.importAllAsked
            ) { asked in
                Button("Start Imports") { model.confirmImportAll(asked) }
                Button("Cancel", role: .cancel) {}
            } message: { asked in
                Text(model.importAllMessage(asked.count))
            }
        }

        private var budget: some View {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Room budget")
                    TextField("None", text: $budgetText)
                        .frame(width: 100)
                        .focused($isBudgetFocused)
                        .onSubmit { model.setProductsRoomBudget(budgetText) }
                        .accessibilityLabel("Room budget in dollars")
                    Text("USD").foregroundStyle(.secondary)
                    Button("Set") { model.setProductsRoomBudget(budgetText) }
                        .controlSize(.small)
                }
                if let problem = state.budgetProblem {
                    Text(problem).font(.caption).foregroundStyle(colors.hard)
                } else if let total = state.plan?.total, let line = ProductPlanText.budget(total) {
                    Text(line)
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(total.excess == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(colors.hard))
                }
            }
        }

        private var previewHelp: String {
            if model.listingServices == nil { return "Not available in this build" }
            if state.awaitsPlan { return ProductPlanText.awaitsPlan }
            return model.canPreviewProducts ? ProductPreviewText.buttonHelp : "No product is proposed for this room"
        }

        private var importAllHelp: String {
            if model.listingServices == nil { return "Not available in this build" }
            if state.awaitsPlan { return ProductPlanText.awaitsPlan }
            if model.importAllCount == 0 { return "No proposed product is left to import" }
            return "Import the product proposed for each item, after a question"
        }

        private var asksToImportAll: Binding<Bool> {
            Binding(get: { state.importAllAsked != nil }, set: { if !$0 { model.cancelImportAll() } })
        }
    }

    /// Under the rows: the products marked Not Interested (decision 2100), reading sizes on their own and the setting
    /// that turns it off, and every source's credit once.
    struct ProductsFooter: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let state: StudioModel.ProductsState

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                NotInterestedLine(
                    products: state.plan?.dismissed ?? [], profile: state.profile, outOfDate: state.outOfDate,
                    credits: state.credits, thumbnails: state.thumbnails, cache: model.suggestionThumbnails,
                    isEnabled: !state.awaitsPlan,
                    isShown: Binding(get: { state.showsDismissed }, set: { model.setDismissedProductsShown($0) }),
                    showAgain: { model.showProductAgain($0) })
                if model.listingServices != nil {
                    AutoSizeReadToggle(model: model)
                    AutoSizeReadLine(model: model)
                }
                if let problem = state.pageSizesProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(colors.soft)
                }
                if let problem = state.pinsProblem {
                    Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(colors.soft)
                }
                if let footer = state.footer {
                    Text(footer).foregroundStyle(.secondary)
                }
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    /// Layout > Export Shopping List…: the save panel for the Markdown list, its CSV written beside it (decision 1229).
    enum ShoppingListPanel {
        @MainActor static func run(_ model: StudioModel) {
            guard model.canExportShoppingList, let state = model.products else { return }
            let panel = NSSavePanel()
            panel.title = "Export Shopping List"
            panel.message = "The layout's products and pieces as Markdown, with a CSV file beside it."
            panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
            panel.nameFieldStringValue = "\(state.roomSlug)-\(state.variant).md"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            Task { await model.exportShoppingList(to: url) }
        }
    }
#endif
