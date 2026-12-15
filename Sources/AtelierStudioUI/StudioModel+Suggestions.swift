#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// The Suggest… sheet over one item (decision 872): the index's candidates for it, best first, and what the
        /// filters hid. The shortlist's fit lands after the list.
        struct SuggestionSheetState {
            var target: SuggestionTarget
            var item: PlacedItem
            var profile: DesignProfile?
            var candidates: [SuggestionCandidate] = []
            var hidden = SuggestionHiddenCounts()
            var budget: Money?
            /// The budget as typed, kept until it reads.
            var budgetText = ""
            var budgetProblem: String?
            var showOffStyle = false
            var includeSizeUnknown = false
            var isLoading = true
            var isChecking = false
            var problem: String?
        }

        /// A piece saved from a suggestion's import, offered for the item it was imported for (decision 873).
        struct SavedSuggestion: Identifiable, Equatable {
            var id = UUID()
            var pieceID: String
            var name: String
            var target: SuggestionTarget
        }

        /// Whether Suggest… may open on the selected item: the index is set and a piece may be chosen.
        var canSuggest: Bool {
            suggestionStore != nil && suggestionSheet == nil && canChoosePiece && !isAnySheetOpen
        }

        /// The key a budget is kept under: the house's folder, the room, the layout and the item.
        func suggestionItemKey(_ target: SuggestionTarget) -> SuggestionItemKey {
            SuggestionItemKey(
                house: house.url.lastPathComponent, room: target.roomSlug, variant: target.variant,
                itemID: target.itemID)
        }

        /// Opens Suggest… on the selected item and reads its candidates off the main actor.
        func openSuggestions() {
            guard canSuggest, let openRoom, let activeVariant, let itemID = selectedItemID,
                let layout = session?.layout, let item = layout.item(itemID), let store = suggestionStore
            else { return }
            let target = SuggestionTarget(roomSlug: openRoom.slug, variant: activeVariant, itemID: itemID)
            var state = SuggestionSheetState(
                target: target, item: item, profile: StudioModel.profile(for: layout, in: playbook))
            if let budget = try? store.budget(for: suggestionItemKey(target)) {
                state.budget = budget
                state.budgetText = SuggestionSheetText.budget(budget)
            }
            suggestionSheet = state
            refreshSuggestions()
        }

        /// Reads the index and matches the sheet's item again, then checks the shortlist; a result lands only for the
        /// sheet still up over the same item and layout.
        func refreshSuggestions() {
            guard var state = suggestionSheet, let store = suggestionStore, let openRoom,
                let layout = session?.layout
            else { return }
            suggestionTask?.cancel()
            suggestionGeneration += 1
            let generation = suggestionGeneration
            state.isLoading = state.candidates.isEmpty
            suggestionSheet = state
            let query = state
            let room = openRoom.room
            let pieces = pieces
            let checker = pieceFitChecker
            suggestionTask = Task.detached(priority: .userInitiated) { [weak self] in
                let read: Result<SuggestionList, SuggestionStoreError>
                do throws(SuggestionStoreError) {
                    let products = SuggestionSources.showable(
                        try store.products(), registry: SourceRegistry.loadInstalled(store: store), now: Date())
                    let judgments = try store.judgments()
                    let dismissed = try store.dismissed(profileID: query.profile?.id)
                    read = .success(
                        SuggestionMatcher.candidates(
                            SuggestionQuery(
                                item: query.item, profile: query.profile, budget: query.budget,
                                dismissed: dismissed, tastePieces: pieces, showOffStyle: query.showOffStyle,
                                includeSizeUnknown: query.includeSizeUnknown),
                            products: products, judgments: judgments))
                } catch {
                    read = .failure(error)
                }
                guard !Task.isCancelled else { return }
                await self?.receiveSuggestions(read, generation: generation, checking: true)
                guard case .success(let list) = read, !list.candidates.isEmpty else { return }
                // The shortlist through the picker's checker, `PieceFit` by default (decision 870).
                let shortlist = list.candidates.prefix(SuggestionConstants.shortlist).map { candidate in
                    var candidate = candidate
                    candidate.fit = checker(
                        SuggestionMatcher.transientPiece(for: candidate, item: query.item), layout,
                        query.target.variant, room, query.profile, query.item.id)
                    return candidate
                }
                let checked =
                    SuggestionFitCheck.fitOrder(Array(shortlist))
                    + list.candidates.dropFirst(SuggestionConstants.shortlist)
                guard !Task.isCancelled else { return }
                await self?.receiveSuggestions(
                    .success(SuggestionList(candidates: checked, hidden: list.hidden)), generation: generation,
                    checking: false)
            }
        }

        private func receiveSuggestions(
            _ read: Result<SuggestionList, SuggestionStoreError>, generation: Int, checking: Bool
        ) {
            guard suggestionGeneration == generation, var state = suggestionSheet else { return }
            state.isLoading = false
            switch read {
            case .success(let list):
                state.candidates = list.candidates
                state.hidden = list.hidden
                state.isChecking = checking && !list.candidates.isEmpty
                state.problem = nil
            case .failure(let error):
                state.candidates = []
                state.isChecking = false
                state.problem = error.description
            }
            suggestionSheet = state
        }

        /// Waits until the sheet's reading and checks end, for tests and screenshots.
        func waitForSuggestions() async {
            await suggestionTask?.value
        }

        func closeSuggestions() {
            suggestionTask?.cancel()
            suggestionTask = nil
            suggestionGeneration += 1
            suggestionSheet = nil
        }

        /// The two filters the sheet offers: off-style products, and products whose size is unknown.
        func setSuggestionFilters(showOffStyle: Bool? = nil, includeSizeUnknown: Bool? = nil) {
            guard var state = suggestionSheet else { return }
            if let showOffStyle { state.showOffStyle = showOffStyle }
            if let includeSizeUnknown { state.includeSizeUnknown = includeSizeUnknown }
            suggestionSheet = state
            refreshSuggestions()
        }

        /// The budget typed into the sheet: dollars, written for the item, or cleared when empty; anything else is
        /// refused with words and nothing changes.
        func setSuggestionBudget(_ text: String) {
            guard var state = suggestionSheet, let store = suggestionStore else { return }
            state.budgetText = text
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let budget: Money?
            if trimmed.isEmpty {
                budget = nil
            } else if let amount = SuggestionSheetText.dollars(trimmed) {
                budget = Money(amount: amount, currency: "USD")
            } else {
                state.budgetProblem = "Type a budget in dollars, such as 2,000."
                suggestionSheet = state
                return
            }
            do throws(SuggestionStoreError) {
                try store.setBudget(budget, for: suggestionItemKey(state.target))
            } catch {
                state.budgetProblem = error.description
                suggestionSheet = state
                return
            }
            state.budget = budget
            state.budgetProblem = nil
            suggestionSheet = state
            refreshSuggestions()
        }

        /// Not Interested: the product hidden under the layout's style, written to the index's feedback.
        func dismissSuggestion(_ productID: String) {
            guard var state = suggestionSheet, let store = suggestionStore else { return }
            do throws(SuggestionStoreError) {
                try store.dismiss(productID: productID, profileID: state.profile?.id)
            } catch {
                state.problem = error.description
                suggestionSheet = state
                return
            }
            state.candidates.removeAll { $0.product.id == productID }
            state.hidden.dismissed += 1
            suggestionSheet = state
        }

        /// Import: the product's page started as an import row that remembers the item, through Add from Product
        /// Page…'s steps; the sheet goes down.
        func importSuggestion(_ productID: String) {
            guard let state = suggestionSheet,
                let candidate = state.candidates.first(where: { $0.product.id == productID }),
                let url = URL(string: candidate.product.pageURL)
            else { return }
            guard listingServices != nil else {
                notice = Notice(message: "Importing a product needs Drawing Room's listing services.")
                return
            }
            closeSuggestions()
            guard let row = startListing(url: url, name: candidate.product.name) else { return }
            updateListingRow(row) { $0.target = state.target }
        }

        /// A targeted import's piece is saved: kept for Use for….
        func suggestionPieceSaved(_ piece: Piece, target: SuggestionTarget) {
            savedSuggestions.removeAll { $0.target == target && $0.pieceID == piece.id }
            savedSuggestions.insert(SavedSuggestion(pieceID: piece.id, name: piece.name, target: target), at: 0)
        }

        /// Whether Use for… may act now: its room and layout are the ones open, the item is there and unlocked, the
        /// piece is in the catalog, and nothing holds the window.
        func canUseSaved(_ saved: SavedSuggestion) -> Bool {
            guard openRoom?.slug == saved.target.roomSlug, activeVariant == saved.target.variant,
                let item = session?.layout.item(saved.target.itemID), !item.locked,
                pieces.contains(where: { $0.id == saved.pieceID })
            else { return false }
            return canChangeStyle && !isAnySheetOpen && suggestionSheet == nil && piecePicker == nil
        }

        /// Why Use for… is off, for its help.
        func useSavedHelp(_ saved: SavedSuggestion) -> String {
            if openRoom?.slug != saved.target.roomSlug || activeVariant != saved.target.variant {
                return "Open \(saved.target.roomSlug) / \(saved.target.variant) to use it"
            }
            guard let item = session?.layout.item(saved.target.itemID) else {
                return "The layout no longer has \(saved.target.itemID)"
            }
            if item.locked { return "Unlock \(saved.target.itemID) to use it" }
            if !pieces.contains(where: { $0.id == saved.pieceID }) { return "The piece is no longer in the catalog" }
            return "Put \(saved.name) on \(saved.target.itemID)"
        }

        /// Use for…: the piece on its item as one step, a rug given its width across turned a quarter.
        func useSaved(_ id: UUID) async {
            guard let saved = savedSuggestions.first(where: { $0.id == id }), canUseSaved(saved),
                let item = session?.layout.item(saved.target.itemID),
                let piece = pieces.first(where: { $0.id == saved.pieceID })
            else { return }
            let operations = SuggestionUse.operations(item: item, piece: piece)
            let outcome = await apply(operations, named: SuggestionUse.stepName(itemID: item.id))
            if outcome != nil { savedSuggestions.removeAll { $0.id == id } }
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Done: the saved piece stays in the catalog and leaves the list.
        func forgetSaved(_ id: UUID) {
            savedSuggestions.removeAll { $0.id == id }
        }
    }
#endif
