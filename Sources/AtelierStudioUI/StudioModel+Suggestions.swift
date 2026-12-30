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
            /// The style products are ranked and dismissed under: the layout's, or `nil` when it has none or has the
            /// profile of learned targets alone, which no product is judged against (decision 1242).
            var profile: DesignProfile?
            /// The profile the layout is scored under, which the shortlist's fit is checked with.
            var fitProfile: DesignProfile?
            /// The profile the placed pieces are closest to, a weak term when the layout names none (decision 1067).
            var piecesProfile: DesignProfile?
            var candidates: [SuggestionCandidate] = []
            /// The products of the item's kind whose size is unknown, listed apart (decision 980).
            var sizeUnknown: [SuggestionCandidate] = []
            /// The products only Not Interested keeps out of the list, and whether they are shown (decision 2100).
            var dismissed: [SuggestionCandidate] = []
            var showsDismissed = false
            var hidden = SuggestionHiddenCounts()
            var budget: Money?
            /// The budget as typed, kept until it reads.
            var budgetText = ""
            var budgetProblem: String?
            var showOffStyle = false
            /// Whether the size-unknown section is open; it starts closed (decision 980).
            var showsSizeUnknown = false
            /// What the last Read Size from Page over this item found (decision 982).
            var sizeReadMessage: String?
            /// Why the sizes read from pages are ignored, when `page-sizes.json` cannot be read (decision 989).
            var pageSizesProblem: String?
            /// The time the list was read at, which decides what is out of date.
            var now = Date()
            /// The credit each product's sources require, by product ID (decision 951).
            var credits: [String: [String]] = [:]
            /// The credits of the whole list, each once, for the footer.
            var footerCredits: [String] = []
            var uncredited: [String] = []
            /// The names of every source that lists one of the products.
            var sourceNames: [String] = []
            /// The products shown as out of date, by ID (decision 1868).
            var outOfDate: Set<String> = []
            /// Which catalogs of the list were not fetched lately, in words; `nil` with none.
            var outOfDateLine: String?
            /// The thumbnail each product may load, by product ID; a product without one shows the placeholder
            /// (decisions 1010 and 1011).
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            /// Each source's declared hosts, looked up once for the sheet's life (decision 1022).
            var thumbnailHosts: SuggestionThumbnailHostLookup?
            /// The size-unknown products a read on its own may load: current, under terms the studio may show (decision
            /// 1130).
            var autoReadable: Set<String> = []
            var isLoading = true
            var isChecking = false
            var problem: String?
            /// Why the last dismissal, or the last Show Again, could not be written; it is taken back (decision 1761).
            var choiceProblem: String?
        }

        /// A piece saved from a suggestion's import, offered for the item it was imported for (decision 873).
        struct SavedSuggestion: Identifiable, Equatable {
            var id = UUID()
            var pieceID: String
            var name: String
            var target: SuggestionTarget
            /// The source it came from, whose credit the row shows while the source is installed (decision 951).
            var source: String?
            /// The thumbnail Suggest… asked for the product, under the same policy; `nil` shows the placeholder
            /// (decision 1032).
            var thumbnail: SuggestionThumbnailRequest?
        }

        /// What a reading adds to its list: the credits to show with it and when it was read.
        struct SuggestionAnnotations: Sendable {
            var credits: [String: [String]] = [:]
            var footerCredits: [String] = []
            var sourceNames: [String] = []
            /// The sources of rows that carry no credit, for a footer that does not let a credit cover them.
            var uncredited: [String] = []
            /// The products shown as out of date, and the line that names their catalogs (decision 1868).
            var outOfDate: Set<String> = []
            var outOfDateLine: String?
            var now = Date()
            var pageSizesProblem: String?
            /// The thumbnails the rows may load, under each source's effective terms and its plugin's policy.
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            /// The size-unknown products a read on its own may load (decision 1130).
            var autoReadable: Set<String> = []
        }

        /// Whether Suggest… may open on the selected item: the index is set and a piece may be chosen; never while
        /// Products is open (decision 1231).
        var canSuggest: Bool {
            suggestionStore != nil && suggestionSheet == nil && canChoosePiece && !isAnySheetOpen
                && mode != .products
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
            var state = SuggestionSheetState(target: target, item: item)
            setProfiles(of: &state, for: layout)
            if let budget = budget(for: suggestionItemKey(target), in: store) {
                state.budget = budget
                state.budgetText = SuggestionSheetText.budget(budget)
            }
            state.thumbnailHosts = SuggestionThumbnailHostLookup(
                plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent()))
            suggestionSheet = state
            // A new opening: its own count of reads on their own, and its own hosts skipped (decision 1130).
            stopAutoSizeReads()
            autoSizeRead.reset(for: target)
            // A failure is remembered while a sheet is up and asked for again when one opens (decision 1013).
            suggestionThumbnails.forgetFailures()
            suggestionThumbnails.setLoader(thumbnailBinding?.makeLoader())
            refreshSuggestions()
        }

        /// The profiles `state`'s products are ranked and checked under, from the layout's.
        private func setProfiles(of state: inout SuggestionSheetState, for layout: Layout) {
            let layoutProfile = profile(for: layout)
            state.profile = layoutProfile?.isLearnedOnly == true ? nil : layoutProfile
            state.fitProfile = layoutProfile
            state.piecesProfile = nil
            if state.profile == nil, let closest = closestStyleID {
                state.piecesProfile = pieceStyleProfiles.first { $0.id == closest }
            }
        }

        /// The playbook was read again and the profiles named in `changed` are others now: an open sheet over a layout
        /// under one of them loses its checks and is matched and checked again (decision 1250).
        func recheckSuggestions(profilesChanged changed: Set<String>) {
            guard var state = suggestionSheet, let layout = session?.layout,
                layout.provenance.profileID.map(changed.contains) == true
            else { return }
            setProfiles(of: &state, for: layout)
            for index in state.candidates.indices { state.candidates[index].fit = nil }
            state.isChecking = !state.candidates.isEmpty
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
            let pieces = tastePieces
            let checker = pieceFitChecker
            let cache = productCache
            let scripted = thumbnailBinding?.scripted ?? false
            // Those whose write still waits are dismissed as much as the stored ones (decision 1761).
            let pendingDismissals = pendingDismissals(profileID: query.profile?.id)
            suggestionTask = Task.detached(priority: .userInitiated) { [weak self] in
                let read: Result<SuggestionList, SuggestionStoreError>
                var annotations = SuggestionAnnotations()
                do throws(SuggestionStoreError) {
                    // A refresh another has replaced reads and ranks nothing (decision 1978).
                    guard !Task.isCancelled else { return }
                    let registry = SourceRegistry.loadInstalled(store: store)
                    let now = Date()
                    annotations.now = now
                    guard let indexed = try cache.products(of: store) else { return }
                    let products = SuggestionSources.showable(indexed, registry: registry, now: now)
                    let judgments = try store.judgments()
                    var dismissed = try store.dismissed(profileID: query.profile?.id)
                    for (productID, isDismissed) in pendingDismissals {
                        if isDismissed { dismissed.insert(productID) } else { dismissed.remove(productID) }
                    }
                    let (pageSizes, pageSizesProblem) = store.pageSizesForMatching()
                    annotations.pageSizesProblem = pageSizesProblem
                    guard !Task.isCancelled else { return }
                    read = .success(
                        SuggestionMatcher.candidates(
                            SuggestionQuery(
                                item: query.item, profile: query.profile, budget: query.budget,
                                dismissed: dismissed, tastePieces: pieces, showOffStyle: query.showOffStyle,
                                piecesProfile: query.piecesProfile),
                            products: products, judgments: judgments, pageSizes: pageSizes))
                    if case .success(let list) = read {
                        let shown = (list.candidates + list.sizeUnknown).map(\.product)
                        // The hidden products are listed on their own, each with its credit, photo and price.
                        let listed = shown + list.dismissed.map(\.product)
                        for product in listed {
                            annotations.credits[product.id] = SuggestionAttribution.credits(
                                for: product, registry: registry)
                        }
                        annotations.footerCredits = SuggestionAttribution.footerCredits(
                            for: shown, registry: registry)
                        annotations.sourceNames = SuggestionAttribution.sourceNames(of: shown, registry: registry)
                        annotations.uncredited = SuggestionAttribution.uncreditedSources(in: shown, registry: registry)
                        annotations.outOfDateLine = SuggestionSheetText.outOfDate(
                            SuggestionAttribution.outOfDateSources(of: shown, registry: registry, now: now))
                        annotations.outOfDate = Set(
                            listed.filter { SuggestionAttribution.isOutOfDate($0, now: now, registry: registry) }
                                .map(\.id))
                        annotations.autoReadable = SuggestionAutoSizeRead.readable(
                            list.sizeUnknown.map(\.product), registry: registry)
                        if let hosts = query.thumbnailHosts {
                            annotations.thumbnails = SuggestionThumbnailPolicy.requests(
                                for: listed, registry: registry, now: now, hosts: hosts, scripted: scripted)
                        }
                    }
                } catch {
                    read = .failure(error)
                }
                guard !Task.isCancelled else { return }
                await self?.receiveSuggestions(read, generation: generation, checking: true, annotations: annotations)
                guard case .success(let list) = read, !list.candidates.isEmpty else { return }
                // The shortlist through the picker's checker, `PieceFit` by default (decision 870).
                let shortlist = list.candidates.prefix(SuggestionConstants.shortlist).map { candidate in
                    var candidate = candidate
                    candidate.fit = checker(
                        SuggestionMatcher.transientPiece(for: candidate, item: query.item), layout,
                        query.target.variant, room, query.fitProfile, query.item.id)
                    return candidate
                }
                let checked =
                    SuggestionFitCheck.fitOrder(Array(shortlist))
                    + list.candidates.dropFirst(SuggestionConstants.shortlist)
                guard !Task.isCancelled else { return }
                await self?.receiveSuggestions(
                    .success(
                        SuggestionList(
                            candidates: checked, sizeUnknown: list.sizeUnknown, dismissed: list.dismissed,
                            hidden: list.hidden)),
                    generation: generation, checking: false, annotations: annotations)
            }
        }

        private func receiveSuggestions(
            _ read: Result<SuggestionList, SuggestionStoreError>, generation: Int, checking: Bool,
            annotations: SuggestionAnnotations
        ) {
            guard suggestionGeneration == generation, var state = suggestionSheet else { return }
            state.isLoading = false
            switch read {
            case .success(let list):
                state.candidates = list.candidates
                state.sizeUnknown = list.sizeUnknown
                state.dismissed = list.dismissed
                if list.dismissed.isEmpty { state.showsDismissed = false }
                state.hidden = list.hidden
                state.credits = annotations.credits
                state.footerCredits = annotations.footerCredits
                state.uncredited = annotations.uncredited
                state.sourceNames = annotations.sourceNames
                state.outOfDate = annotations.outOfDate
                state.outOfDateLine = annotations.outOfDateLine
                state.now = annotations.now
                state.pageSizesProblem = annotations.pageSizesProblem
                state.thumbnails = annotations.thumbnails
                state.autoReadable = annotations.autoReadable
                state.isChecking = checking && !list.candidates.isEmpty
                state.problem = nil
            case .failure(let error):
                state.candidates = []
                state.outOfDateLine = nil
                state.sizeUnknown = []
                state.dismissed = []
                state.showsDismissed = false
                state.thumbnails = [:]
                state.autoReadable = []
                state.isChecking = false
                state.problem = error.description
            }
            suggestionSheet = state
            startAutoSizeReads()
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
            releaseProductCache()
            suggestionThumbnails.cancelAll()
            // Closing the sheet stops its reads on their own, the page under way included (decision 1130); never
            // Products' (decision 1232).
            if case .sheet? = autoSizeRead.scope {
                stopAutoSizeReads()
                autoSizeRead.reset(for: nil)
            }
        }

        /// Asks for the thumbnails of the rows a screenshot shows, the list's first and, when the size-unknown section is
        /// open, its first, and waits for them (decision 1014).
        func prepareSuggestionThumbnails(rows: Int = 8) async {
            guard let state = suggestionSheet else { return }
            var shown = state.candidates.prefix(rows).map(\.product.id)
            if state.showsSizeUnknown { shown += state.sizeUnknown.prefix(rows).map(\.product.id) }
            if state.showsDismissed { shown += state.dismissed.prefix(rows).map(\.product.id) }
            for id in shown {
                if let request = state.thumbnails[id] { suggestionThumbnails.want(request) }
            }
            await suggestionThumbnails.waitForLoads()
            await suggestionThumbnails.enlarged?.waitForLoads()
        }

        /// The filter the sheet offers: off-style products.
        func setSuggestionFilters(showOffStyle: Bool) {
            guard var state = suggestionSheet else { return }
            state.showOffStyle = showOffStyle
            suggestionSheet = state
            refreshSuggestions()
        }

        /// Opens or closes the size-unknown section; the list is not read again.
        func setSizeUnknownShown(_ shown: Bool) {
            suggestionSheet?.showsSizeUnknown = shown
        }

        /// The budget typed into the sheet: dollars, written for the item, or cleared when empty; anything else is
        /// refused with words and nothing changes. The list follows at once; the write waits its turn off the main actor
        /// (decision 1761).
        func setSuggestionBudget(_ text: String) {
            guard var state = suggestionSheet, let store = suggestionStore else { return }
            guard !isMovingHouse else {
                suggestionSheet?.budgetProblem = StudioModel.houseMoving
                return
            }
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
            let key = suggestionItemKey(state.target)
            let target = state.target
            writeChoice(.budget(budget, key: key.key), in: store) { store throws(SuggestionStoreError) in
                try store.setBudget(budget, for: key)
            } then: { model, result in
                // The list goes back to the budget that is kept, unless another was typed since.
                guard case .failure(let error) = result, model.suggestionSheet?.target == target,
                    model.pendingBudget(key.key) == nil
                else { return }
                model.suggestionSheet?.budget = model.budget(for: key, in: store)
                model.suggestionSheet?.budgetProblem = error.description
                model.refreshSuggestions()
            }
            state.budget = budget
            state.budgetProblem = nil
            suggestionSheet = state
            refreshSuggestions()
        }

        /// Not Interested: the product hidden under the layout's style at once, and written to the index's feedback off
        /// the main actor (decision 1761).
        func dismissSuggestion(_ productID: String) {
            guard var state = suggestionSheet, let store = suggestionStore else { return }
            cancelSizeRead(productID)
            let profileID = state.profile?.id
            let target = state.target
            let date = Date()
            let candidate = (state.candidates + state.sizeUnknown).first { $0.product.id == productID }
            let taste = candidate.flatMap { dismissalEvent(of: $0) }
            state.choiceProblem = nil
            writeChoice(.dismissal(productID: productID, profileID: profileID), in: store) {
                store throws(SuggestionStoreError) in
                try store.dismiss(productID: productID, profileID: profileID, date: date)
            } then: { model, result in
                switch result {
                case .success:
                    if let taste { model.recordDismissal(taste) }
                case .failure(let error):
                    guard model.suggestionSheet?.target == target else { return }
                    model.suggestionSheet?.choiceProblem = error.description
                    model.refreshSuggestions()
                }
            }
            if state.sizeUnknown.contains(where: { $0.product.id == productID }) {
                state.sizeUnknown.removeAll { $0.product.id == productID }
                state.hidden.sizeUnknown -= 1
            } else {
                state.candidates.removeAll { $0.product.id == productID }
            }
            if let candidate { state.dismissed.insert(candidate, at: 0) }
            state.hidden.dismissed += 1
            suggestionSheet = state
            // A reading under way began before the product was hidden, and would list it again.
            if state.isLoading || state.isChecking { refreshSuggestions() }
        }

        /// Shows or hides the products marked Not Interested (decision 2100).
        func setDismissedShown(_ shown: Bool) {
            suggestionSheet?.showsDismissed = shown
        }

        /// Show Again: the product back in its place at once, under the layout's style alone, and the dismissal taken
        /// back off the main actor (decision 2100).
        func showSuggestionAgain(_ productID: String) {
            guard var state = suggestionSheet, let store = suggestionStore,
                let candidate = state.dismissed.first(where: { $0.product.id == productID })
            else { return }
            let target = state.target
            state.choiceProblem = nil
            state.dismissed.removeAll { $0.product.id == productID }
            state.hidden.dismissed -= 1
            if state.dismissed.isEmpty { state.showsDismissed = false }
            suggestionSheet = state
            writeShowAgain(candidate, profileID: state.profile?.id, in: store) { model, error in
                guard model.suggestionSheet?.target == target else { return }
                model.suggestionSheet?.choiceProblem = error.description
                model.refreshSuggestions()
            }
            refreshSuggestions()
        }

        /// The first `count` products listed marked Not Interested, one after another, and the list of them opened, for
        /// `--not-interested`.
        func markSuggestionsNotInterested(_ count: Int) async {
            for _ in 0..<count {
                guard let first = suggestionSheet?.candidates.first else { break }
                dismissSuggestion(first.product.id)
            }
            await waitForSuggestions()
            setDismissedShown(true)
        }

        /// Writes that a product is shown again under `profileID`, then tells the taste log; `failed` with why when it
        /// cannot be written.
        func writeShowAgain(
            _ candidate: SuggestionCandidate, profileID: String?, in store: SuggestionStore,
            failed: @escaping @MainActor (StudioModel, SuggestionStoreError) -> Void
        ) {
            let productID = candidate.product.id
            let taste = dismissalEvent(of: candidate, shownAgain: true)
            let date = Date()
            writeChoice(.shownAgain(productID: productID, profileID: profileID), in: store) {
                store throws(SuggestionStoreError) in
                try store.showAgain(productID: productID, profileID: profileID, date: date)
            } then: { model, result in
                switch result {
                case .success:
                    if let taste { model.recordDismissal(taste) }
                case .failure(let error): failed(model, error)
                }
            }
        }

        /// Import: the product's page started as an import row that remembers the item, through Add from Product
        /// Page…'s steps; the sheet goes down.
        func importSuggestion(_ productID: String) {
            guard let state = suggestionSheet,
                let candidate = (state.candidates + state.sizeUnknown).first(where: { $0.product.id == productID })
            else { return }
            importSuggestion(
                candidate: candidate, target: state.target, now: state.now, thumbnail: state.thumbnails[productID])
        }

        /// `candidate`'s page started as an import row that remembers `target`, for Suggest… and for a proposal of the
        /// designer conversation (decision 1214). `false`, with a notice when there is a reason to give, when none starts.
        @discardableResult
        func importSuggestion(
            candidate: SuggestionCandidate, target: SuggestionTarget, now: Date,
            thumbnail: SuggestionThumbnailRequest? = nil
        ) -> Bool {
            guard let url = URL(string: candidate.product.pageURL) else { return false }
            guard listingServices != nil else {
                notice = Notice(message: "Importing a product needs Drawing Room's listing services.")
                return false
            }
            // The source and terms the suggestion carried, kept for the piece the import saves (decision 953).
            // The chosen size's entry and size too, for a product sold in several (decision 1142).
            let origin = SuggestionOrigin.make(from: candidate, registry: sourceRegistry(), now: now)
            if suggestionSheet != nil { closeSuggestions() }
            guard let row = startListing(url: url, name: candidate.product.name) else { return false }
            updateListingRow(row) {
                $0.target = target
                $0.origin = origin
                $0.thumbnail = thumbnail
            }
            return true
        }

        /// A targeted import's piece is saved: kept for Use for…, with the thumbnail Suggest… showed for it (decision
        /// 1032). The image Suggest… already decoded is carried over; otherwise the row's own cache loads it, through a
        /// loader from the same binding, when the row comes on screen.
        func suggestionPieceSaved(
            _ piece: Piece, target: SuggestionTarget, source: String? = nil,
            thumbnail: SuggestionThumbnailRequest? = nil
        ) {
            savedSuggestions.removeAll { $0.target == target && $0.pieceID == piece.id }
            savedSuggestions.insert(
                SavedSuggestion(
                    pieceID: piece.id, name: piece.name, target: target, source: source, thumbnail: thumbnail),
                at: 0)
            guard let thumbnail else { return }
            if let image = suggestionThumbnails.image(for: thumbnail) {
                savedSuggestionThumbnails.adopt(image, for: thumbnail)
            }
            if !savedSuggestionThumbnails.hasLoader {
                savedSuggestionThumbnails.setLoader(thumbnailBinding?.makeLoader())
            }
        }

        /// The first suggested product's photo opened larger, for `--suggest-photo`.
        func openFirstSuggestedPhoto() {
            guard let state = suggestionSheet,
                let request = state.candidates.lazy.compactMap({ state.thumbnails[$0.product.id] }).first
            else { return }
            suggestionThumbnails.slot(for: request).opensLarger = true
        }

        /// The saved rows' thumbnails let go of their loader once no saved row is left; their images stay in memory for
        /// the session, as Suggest…'s do.
        private func releaseSavedThumbnailsIfDone() {
            if !savedSuggestions.contains(where: { $0.thumbnail != nil }) { savedSuggestionThumbnails.cancelAll() }
        }

        /// The thumbnail Suggest… would ask for the index's first product that may show one, under the same policy and
        /// the bound loader's rule: `--suggest-saved`'s, over the made-up index (decision 1032).
        func firstSuggestionThumbnail() -> SuggestionThumbnailRequest? {
            guard let store = suggestionStore, let binding = thumbnailBinding, let products = try? store.products()
            else { return nil }
            let registry = SourceRegistry.loadInstalled(store: store)
            let hosts = SuggestionThumbnailHostLookup(
                plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent()))
            let now = Date()
            return products.lazy.compactMap {
                SuggestionThumbnailPolicy.request(
                    for: $0, registry: registry, now: now, hosts: hosts.hosts(of:), scripted: binding.scripted)
            }.first
        }

        /// Asks for the saved rows' thumbnails and waits for them, for screenshots.
        func prepareSavedSuggestionThumbnails() async {
            for saved in savedSuggestions {
                if let request = saved.thumbnail { savedSuggestionThumbnails.want(request) }
            }
            await savedSuggestionThumbnails.waitForLoads()
        }

        /// The words about where a piece imported from a suggestion came from, with its source's credit while the
        /// source is installed (decisions 951 and 953); `nil` for a piece that did not come from one.
        func suggestionOriginWords(of piece: Piece) -> String? {
            guard let origin = piece.suggestedFrom else { return nil }
            let registry =
                suggestionStore.map { SourceRegistry.loadInstalled(store: $0) } ?? SourceRegistry(sources: [])
            return SuggestionOrigin.words(origin, registry: registry)
        }

        /// The credit a source requires, by its ID, while it is installed.
        func suggestionCredit(forSource source: String) -> String? {
            _ = sourceRegistryVersion
            return sourceRegistry().source(id: source)?.terms.attribution
        }

        /// The items Use for… acts on: those of the target still in the layout and unlocked (decision 1224); none while
        /// another room or layout is open.
        private func usableItems(_ saved: SavedSuggestion) -> [PlacedItem] {
            guard openRoom?.slug == saved.target.roomSlug, activeVariant == saved.target.variant,
                let layout = session?.layout
            else { return [] }
            return saved.target.itemIDs.compactMap { layout.item($0) }.filter { !$0.locked }
        }

        /// Whether Use for… may act now: its room and layout are the ones open, an item of its target is there and
        /// unlocked (decision 1224), the piece is in the catalog, and nothing holds the window.
        func canUseSaved(_ saved: SavedSuggestion) -> Bool {
            guard !usableItems(saved).isEmpty, pieces.contains(where: { $0.id == saved.pieceID }) else { return false }
            // Products' rows import for Use for… too, so it acts in that mode as in editing (decision 1231).
            let editing =
                canChangeStyle
                || (mode == .products && !isDragging && repairProposal == nil && improvementProposal == nil
                    && sendState == nil)
            return editing && !isAnySheetOpen && suggestionSheet == nil && piecePicker == nil
        }

        /// Use for…'s title, naming the first item it would act on.
        func useSavedTitle(_ saved: SavedSuggestion) -> String {
            "Use for \(usableItems(saved).first?.id ?? saved.target.itemID)"
        }

        /// What Use for… does, or why it is off, for its help.
        func useSavedHelp(_ saved: SavedSuggestion) -> String {
            if openRoom?.slug != saved.target.roomSlug || activeVariant != saved.target.variant {
                return
                    "Open \(roomName(saved.target.roomSlug)) / \(layoutName(saved.target.variant, inRoom: saved.target.roomSlug)) to use it"
            }
            let usable = usableItems(saved)
            if usable.isEmpty {
                // Every item left is locked.
                if let locked = saved.target.itemIDs.first(where: { session?.layout.item($0) != nil }) {
                    return "Unlock \(locked) to use it"
                }
                return "The layout no longer has \(saved.target.itemID)"
            }
            if !pieces.contains(where: { $0.id == saved.pieceID }) { return "The piece is no longer in the catalog" }
            return "Put \(saved.name) on \(usable.map(\.id).joined(separator: ", "))"
        }

        /// Use for…: the piece on every item of its target still in the layout and unlocked, as one step (decision
        /// 1224), a rug given its width across turned a quarter.
        func useSaved(_ id: UUID) async {
            guard let saved = savedSuggestions.first(where: { $0.id == id }), canUseSaved(saved),
                let piece = pieces.first(where: { $0.id == saved.pieceID })
            else { return }
            let items = usableItems(saved)
            let operations = SuggestionUse.operations(items: items, piece: piece)
            let outcome = await apply(operations, named: SuggestionUse.stepName(itemIDs: items.map(\.id)))
            if case .applied = outcome { recordUse(of: piece) }
            if outcome != nil {
                savedSuggestions.removeAll { $0.id == id }
                releaseSavedThumbnailsIfDone()
            }
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Don't Use: the saved piece stays in the catalog and leaves the list.
        func forgetSaved(_ id: UUID) {
            savedSuggestions.removeAll { $0.id == id }
            releaseSavedThumbnailsIfDone()
        }
    }
#endif
