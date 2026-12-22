#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// The Products mode's state (decision 1231): the active layout's product plan, built off the main actor from
        /// the suggestion index, and what the owner chose in it. Non-nil exactly while `mode == .products`.
        struct ProductsState {
            var roomSlug: String
            var variant: String
            var plan: ProductPlan?
            /// Whether a build is under way, for the view's words; what may be acted on is `awaitsPlan`'s.
            var isBuilding = true
            /// Whether the plan shown is older than the layout or the owner's last choice, so Import All, the shopping list
            /// and every row's Import, Pin, Dismiss and Resize to Fit It wait for the next one (decision 1233). A build after a size read alone leaves it off: the plan shown still holds
            /// (decision 1232).
            var awaitsPlan = true
            /// A size was kept while a build was under way: one more build follows it (decision 1232).
            var rebuildsForSizes = false
            var problem: String?
            var selectedRowID: String?
            /// The row the list scrolls to, for a screenshot of one below the first (decision 1235).
            var revealedRowID: String?
            /// The alternates shown in full, by `alternateKey(row:product:)`; the rest are one line each.
            var expanded: Set<String> = []
            /// The rows whose size-unknown products are shown.
            var shownSizeUnknown: Set<String> = []
            /// What Import All asks about while its question is up: what it starts on a yes (decision 1233).
            var importAllAsked: [ImportAllItem]?
            /// How many rows Import All last asked about, kept while its question goes away, so its title does not change.
            var importAllAskedCount = 0
            /// Whether the room budget's field has focus, so the Edit menu's Undo, Redo and Delete go to its text. It goes
            /// with the state, so leaving Products with the field focused leaves nothing behind (decision 1233).
            var isEditingBudget = false
            /// The profile the plan was ranked under, and the pieces' closest one when the layout names none.
            var profile: DesignProfile?
            var piecesProfile: DesignProfile?
            /// The products shown as expired (decision 952).
            var expired: Set<String> = []
            /// The footer: every credit the products shown require, once; `nil` with none shown.
            var footer: String?
            /// The thumbnail each product shown may load, by product ID, under `SuggestionThumbnailPolicy`.
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            /// The size-unknown products a read on its own may load (decision 1232).
            var autoReadable: Set<String> = []
            /// Why `page-sizes.json` could not be read; no page is read on its own meanwhile (decision 1130).
            var pageSizesProblem: String?
            /// The room budget as typed, kept until it reads.
            var roomBudgetText = ""
            var budgetProblem: String?
            /// The time the plan was read at, which decides what is expired.
            var now = Date()
            /// The credit each product shown requires, by product ID (decision 951): the plan's proposals' credits, and
            /// those of the nearest products and the size-unknown ones, which the plan does not credit.
            var credits: [String: [String]] = [:]

            static func alternateKey(row: String, product: String) -> String { "\(row)/\(product)" }

            /// What a product's row reads besides the candidate.
            func rowContext(_ productID: String, isExpired: Bool) -> SuggestionRowContext {
                SuggestionRowContext(
                    profile: profile, isExpired: isExpired, now: now, credits: credits[productID] ?? [])
            }
        }

        /// One import Import All asks about: the product proposed for a row's items when the question was asked.
        struct ImportAllItem: Sendable {
            var roomSlug: String
            var variant: String
            var rowID: String
            var itemIDs: [String]
            var candidate: SuggestionCandidate
            var thumbnail: SuggestionThumbnailRequest?
        }

        /// Why the plan is built again.
        enum ProductPlanRebuild {
            /// The layout, the room, or a pin, dismissal or budget changed: the build under way is out of date.
            case change
            /// A size was read from a page: the plan shown still holds, and so does the build under way.
            case sizeRead
        }

        /// What one build reads and makes, off the main actor.
        struct ProductPlanBuild: Sendable {
            var plan: ProductPlan
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            var credits: [String: [String]] = [:]
            /// The size-unknown products a read on its own may load.
            var autoReadable: Set<String> = []
            var pageSizesProblem: String?
            var expired: Set<String> = []
            var footer: String?
            var profile: DesignProfile?
            var piecesProfile: DesignProfile?
            var now: Date
        }

        /// Whether Products may open, or stays open: a room and variant open, the index set, no sheet up, and neither
        /// the import mode nor the style gallery holding the window.
        var canShowProducts: Bool {
            suggestionStore != nil && openRoom != nil && session != nil && mode != .importing && !isAnySheetOpen
                && suggestionSheet == nil && piecePicker == nil && !showsStyleGallery && !isDragging
        }

        /// The key the layout's pins and room budget are kept under.
        func productsLayoutKey(room: String, variant: String) -> SuggestionLayoutKey {
            SuggestionLayoutKey(house: house.url.lastPathComponent, room: room, variant: variant)
        }

        /// Opens Products over the active layout and builds its plan. Compare All is left first.
        func enterProducts() {
            guard canShowProducts, let openRoom, let activeVariant, let store = suggestionStore else { return }
            if mode == .compareAll { leaveCompareAll() }
            cancelDrag()
            cancelAdding()
            mode = .products
            products = openingProductsState(room: openRoom.slug, variant: activeVariant, store: store)
            // Products' own opening of reads on their own (decision 1232); Suggest… is off meanwhile.
            stopAutoSizeReads()
            autoSizeRead.reset(scope: .products(roomSlug: openRoom.slug, variant: activeVariant))
            // Suggest… is off while Products is open, so the two never share the thumbnail cache (decision 1231).
            suggestionThumbnails.forgetFailures()
            suggestionThumbnails.setLoader(thumbnailBinding?.makeLoader())
            rebuildProductPlan()
        }

        /// Products as it opens on a layout: no plan yet, and the layout's own budget in the field.
        private func openingProductsState(room: String, variant: String, store: SuggestionStore) -> ProductsState {
            var state = ProductsState(roomSlug: room, variant: variant)
            if let budget = try? store.roomBudget(for: productsLayoutKey(room: room, variant: variant)) {
                state.roomBudgetText = SuggestionSheetText.budget(budget)
            }
            return state
        }

        /// Returns to editing; a build under way is dropped.
        func leaveProducts() {
            dropProducts()
            if mode == .products { mode = .edit }
        }

        /// Forgets the mode's state and its build; `mode`'s observer calls it when another mode takes the window.
        func dropProducts() {
            guard products != nil || productsTask != nil else { return }
            productsTask?.cancel()
            productsTask = nil
            productsGeneration += 1
            products = nil
            suggestionThumbnails.cancelAll()
            // Leaving stops the reads on their own, the page under way included (decision 1232).
            if case .products? = autoSizeRead.scope {
                stopAutoSizeReads()
                autoSizeRead.reset(scope: nil)
            }
        }

        /// The active layout or its room changed (a committed edit, an undo or a redo, another variant chosen, the
        /// layout read again from disk, or the room answered or read again): the plan is built again for it. Another
        /// layout's rows go at once, since they would act on the one now shown; the same layout's stay, acting on
        /// nothing until its plan lands (decision 1233). With no session left to build from, Products is left.
        func productsLayoutChanged() {
            guard mode == .products, products != nil else { return }
            guard let openRoom, let activeVariant, let store = suggestionStore, session != nil else {
                return leaveProducts()
            }
            if products?.roomSlug != openRoom.slug || products?.variant != activeVariant {
                // The budget's field stays in the header, so its focus does too.
                let isEditingBudget = products?.isEditingBudget == true
                products = openingProductsState(room: openRoom.slug, variant: activeVariant, store: store)
                products?.isEditingBudget = isEditingBudget
            }
            // Another layout is another opening: its reads start when its plan lands (decision 1232).
            let scope = SizeReadScope.products(roomSlug: openRoom.slug, variant: activeVariant)
            if autoSizeRead.scope != scope {
                stopAutoSizeReads()
                autoSizeRead.reset(scope: scope)
            }
            rebuildProductPlan()
        }

        /// Builds the plan off the main actor; it lands only for the same generation, room and variant. On landing, the
        /// pins the plan could not honor are deleted. A change cancels the build under way; a size read waits for it,
        /// so sizes kept faster than plans build never keep every plan from landing (decision 1232).
        func rebuildProductPlan(after cause: ProductPlanRebuild = .change) {
            guard var state = products, let store = suggestionStore, let openRoom, let layout = session?.layout,
                openRoom.slug == state.roomSlug, activeVariant == state.variant
            else { return }
            if cause == .sizeRead, state.isBuilding {
                products?.rebuildsForSizes = true
                return
            }
            productsTask?.cancel()
            productsGeneration += 1
            let generation = productsGeneration
            state.isBuilding = true
            state.rebuildsForSizes = false
            if cause == .change { state.awaitsPlan = true }
            products = state
            let context = productPlanContext(
                room: openRoom.room, slug: openRoom.slug, variant: state.variant, layout: layout, store: store,
                thumbnails: true)
            productsTask = Task.detached(priority: .userInitiated) { [weak self] in
                let built: Result<ProductPlanBuild, SuggestionStoreError>
                do throws(SuggestionStoreError) {
                    guard let build = try StudioModel.buildProductPlan(context) else { return }
                    built = .success(build)
                } catch {
                    built = .failure(error)
                }
                guard !Task.isCancelled else { return }
                await self?.receiveProductPlan(
                    built, generation: generation, slug: context.slug, variant: context.variant,
                    itemIDs: Set(context.layout.items.map(\.id)))
            }
        }

        /// Takes a build that ended, dropped unless it is the latest one asked for, over the room and variant shown.
        func receiveProductPlan(
            _ built: Result<ProductPlanBuild, SuggestionStoreError>, generation: Int, slug: String, variant: String,
            itemIDs: Set<String>
        ) {
            guard productsGeneration == generation, var state = products, state.roomSlug == slug,
                state.variant == variant
            else { return }
            state.isBuilding = false
            state.awaitsPlan = false
            switch built {
            case .success(let build):
                state.plan = build.plan
                state.thumbnails = build.thumbnails
                state.credits = build.credits
                state.expired = build.expired
                state.footer = build.footer
                state.profile = build.profile
                state.piecesProfile = build.piecesProfile
                state.autoReadable = build.autoReadable
                state.pageSizesProblem = build.pageSizesProblem
                state.now = build.now
                state.problem = nil
                showProducts(build.plan, onCardOf: variant, room: slug)
                if let selected = state.selectedRowID, !build.plan.rows.contains(where: { $0.id == selected }) {
                    state.selectedRowID = nil
                }
                // A pin the plan could not honor is deleted: its product is no longer listed, no longer fits, or
                // another group's pin claimed it first (decision 1231).
                if let store = suggestionStore {
                    for itemID in build.plan.stalePins.keys.sorted() {
                        do throws(SuggestionStoreError) {
                            try store.setPin(
                                nil, for: productsItemKey(room: slug, variant: variant, itemID: itemID),
                                keepingItems: itemIDs)
                        } catch {
                            state.problem = error.description
                        }
                    }
                }
            case .failure(let error):
                state.plan = nil
                state.thumbnails = [:]
                state.credits = [:]
                state.expired = []
                state.footer = nil
                state.autoReadable = []
                state.problem = error.description
            }
            products = state
            // The plan's size-unknown products are read on their own, one page at a time; a run under way goes on,
            // and products it already considered are not planned again (decision 1232).
            startAutoSizeReads()
            if products?.rebuildsForSizes == true { rebuildProductPlan(after: .sizeRead) }
        }

        /// Waits until the plan's build ends, a build started meanwhile included; for tests and screenshots.
        func waitForProductPlan() async {
            while true {
                let generation = productsGeneration
                await productsTask?.value
                if generation == productsGeneration { return }
            }
        }

        // MARK: Building

        /// Everything a build reads from the model, taken on the main actor.
        struct ProductPlanContext: Sendable {
            var room: PreparedRoom
            var slug: String
            var variant: String
            var layout: Layout
            var store: SuggestionStore
            var house: String
            var pieces: [Piece]
            var profile: DesignProfile?
            var piecesProfile: DesignProfile?
            var fitCheck: ProductFitChecking
            var hosts: SuggestionThumbnailHostLookup?
            var scripted: Bool
        }

        func productPlanContext(
            room: PreparedRoom, slug: String, variant: String, layout: Layout, store: SuggestionStore, thumbnails: Bool
        ) -> ProductPlanContext {
            let profile = StudioModel.profile(for: layout, in: playbook)
            var piecesProfile: DesignProfile?
            if profile == nil {
                // The layout's own pieces, which are the open layout's only when it is the one planned (decision 1234).
                let closest =
                    layout == session?.layout
                    ? closestStyleID
                    : PieceStyleBlend.measure(layout, pieces: pieces, profiles: pieceStyleProfiles).closest?.profileID
                piecesProfile = pieceStyleProfiles.first { $0.id == closest }
            }
            return ProductPlanContext(
                room: room, slug: slug, variant: variant, layout: layout, store: store,
                house: house.url.lastPathComponent, pieces: pieces, profile: profile, piecesProfile: piecesProfile,
                fitCheck: pieceFitChecker,
                hosts: thumbnails
                    ? SuggestionThumbnailHostLookup(
                        plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent())) : nil,
                scripted: thumbnailBinding?.scripted ?? false)
        }

        /// Reads what `refreshSuggestions` reads, for every item at once, and builds the plan (decision 1225). Reads
        /// the index only: no page, no model. `nil` when its task was canceled, checked before each fit check.
        nonisolated static func buildProductPlan(_ context: ProductPlanContext) throws(SuggestionStoreError)
            -> ProductPlanBuild?
        {
            guard !Task.isCancelled else { return nil }
            let store = context.store
            let registry = SourceRegistry.loadInstalled(store: store)
            let now = Date()
            let products = SuggestionSources.showable(
                try store.products(), registry: registry, now: now, includeExpired: true)
            let judgments = try store.judgments()
            let dismissed = try store.dismissed(profileID: context.profile?.id)
            let (pageSizes, pageSizesProblem) = store.pageSizesForMatching()
            var itemBudgets: [String: Money] = [:]
            for item in context.layout.items {
                let key = SuggestionItemKey(
                    house: context.house, room: context.slug, variant: context.variant, itemID: item.id)
                if let budget = try store.budget(for: key) { itemBudgets[item.id] = budget }
            }
            let layoutKey = SuggestionLayoutKey(house: context.house, room: context.slug, variant: context.variant)
            let plan = ProductPlanBuilder.build(
                ProductPlanInput(
                    room: context.room, layout: context.layout, variant: context.variant, pieces: context.pieces,
                    profile: context.profile, piecesProfile: context.piecesProfile, products: products,
                    judgments: judgments, pageSizes: pageSizes, dismissed: dismissed, itemBudgets: itemBudgets,
                    roomBudget: try store.roomBudget(for: layoutKey), pins: try store.pins(for: layoutKey),
                    registry: registry, now: now),
                fitCheck: context.fitCheck)
            guard !Task.isCancelled else { return nil }
            var build = ProductPlanBuild(
                plan: plan, pageSizesProblem: pageSizesProblem, profile: context.profile,
                piecesProfile: context.piecesProfile, now: now)
            var shown: [SuggestionProduct] = []
            var seen: Set<String> = []
            for row in plan.rows {
                var candidates = row.sizeUnknown
                switch row.content {
                case .proposal(let proposal):
                    candidates = [proposal.chosen] + proposal.alternates + candidates
                    build.credits.merge(proposal.credits) { first, _ in first }
                case .gap(.noneWithinTolerance(let nearest)):
                    candidates.insert(nearest, at: 0)
                case .gap, .piece:
                    break
                }
                for candidate in candidates where seen.insert(candidate.product.id).inserted {
                    shown.append(candidate.product)
                }
            }
            for product in shown where build.credits[product.id] == nil {
                build.credits[product.id] = SuggestionAttribution.credits(
                    for: product, registry: registry, now: now, includeExpired: true)
            }
            build.expired = Set(
                shown.filter { SuggestionAttribution.isExpired($0, now: now, registry: registry) }.map(\.id))
            if !shown.isEmpty {
                build.footer = SuggestionSheetText.footer(
                    sources: shown.flatMap { $0.sources.map(\.source) },
                    credits: SuggestionAttribution.footerCredits(
                        for: shown, registry: registry, now: now, includeExpired: true),
                    uncredited: SuggestionAttribution.uncreditedSources(in: shown, registry: registry))
            }
            build.autoReadable = SuggestionAutoSizeRead.readable(
                plan.rows.flatMap { $0.sizeUnknown.map(\.product) }, registry: registry, now: now)
            if let hosts = context.hosts {
                build.thumbnails = SuggestionThumbnailPolicy.requests(
                    for: shown, registry: registry, now: now, hosts: hosts, scripted: context.scripted)
            }
            return build
        }

        /// The plan of any room's layout, read and built off the main actor from the index alone, for a design run's
        /// card; the session's layout when the variant is open, else the stored one. Deletes no pin. `nil` with no index
        /// written, when its task was canceled, or when the room, the layout or the index cannot be read: a failure shows
        /// as no line, since the card has no place for its words, and Products says what is wrong when it is opened.
        func productPlanSummary(room slug: String, variant: String) async -> ProductPlan? {
            await productPlan(room: slug, variant: variant)?.plan
        }

        /// `productPlanSummary`'s plan with the layout it was built from, which may have changed since.
        func productPlan(room slug: String, variant: String) async -> (plan: ProductPlan, layout: Layout)? {
            guard let store = suggestionStore, store.hasIndex else { return nil }
            let openedRoom = openRoom?.slug == slug ? openRoom?.room : nil
            let openedLayout = sessions[StudioModel.key(slug, variant)]?.layout
            let house = house
            let reading = Task.detached(priority: .utility) { () -> (room: PreparedRoom, layout: Layout)? in
                do {
                    let project = try house.store(forRoom: slug)
                    let room = try openedRoom ?? PreparedRoom(try project.room())
                    return (room, try openedLayout ?? project.layout(variant: variant))
                } catch {
                    return nil
                }
            }
            guard let read = await reading.value, !Task.isCancelled else { return nil }
            let context = productPlanContext(
                room: read.room, slug: slug, variant: variant, layout: read.layout, store: store, thumbnails: false)
            let building = Task.detached(priority: .utility) { try? StudioModel.buildProductPlan(context)?.plan }
            let plan = await withTaskCancellationHandler {
                await building.value
            } onCancel: {
                building.cancel()
            }
            return plan.map { ($0, read.layout) }
        }

        // MARK: Acting on rows

        func productsItemKey(room: String, variant: String, itemID: String) -> SuggestionItemKey {
            SuggestionItemKey(house: house.url.lastPathComponent, room: room, variant: variant, itemID: itemID)
        }

        func productRow(_ rowID: String) -> ProductPlanRow? {
            products?.plan?.rows.first { $0.id == rowID }
        }

        /// The row a button acts on, its items those still in the layout; `nil` while the plan awaits a change, since the
        /// row may no longer hold, or with no item left (decision 1233).
        private func actionableRow(_ rowID: String) -> ProductPlanRow? {
            guard products?.awaitsPlan == false else { return nil }
            return presentRow(rowID)
        }

        /// The row with its items still in the layout; `nil` with none left.
        private func presentRow(_ rowID: String) -> ProductPlanRow? {
            guard var row = productRow(rowID), let layout = session?.layout else { return nil }
            row.itemIDs.removeAll { layout.item($0) == nil }
            return row.itemIDs.isEmpty ? nil : row
        }

        /// Selects the row and its items on the plan (the design's call, decision 1231).
        func selectProductRow(_ rowID: String) {
            guard let row = presentRow(rowID) else { return }
            products?.selectedRowID = rowID
            selection = ItemSelection(row.itemIDs)
        }

        /// Opens an alternate's one line into its details, or closes it.
        func toggleProductAlternate(_ productID: String, row rowID: String) {
            products?.expanded.formSymmetricDifference([ProductsState.alternateKey(row: rowID, product: productID)])
        }

        /// Shows or hides the row's products whose size is unknown.
        func toggleProductSizeUnknown(row rowID: String) {
            products?.shownSizeUnknown.formSymmetricDifference([rowID])
        }

        /// Pins `productID` to the row's items, on its first item, the others' pins cleared, and builds again.
        func pinProduct(_ productID: String, row rowID: String) {
            guard let row = actionableRow(rowID) else { return }
            setPins(row.itemIDs.enumerated().map { ($1, $0 == 0 ? productID : nil) })
        }

        /// Clears the pins of the row's items and builds again.
        func unpinProduct(row rowID: String) {
            guard let row = actionableRow(rowID) else { return }
            setPins(row.itemIDs.map { ($0, nil) })
        }

        private func setPins(_ pins: [(itemID: String, productID: String?)]) {
            guard let state = products, let store = suggestionStore, let layout = session?.layout else { return }
            let kept = Set(layout.items.map(\.id))
            do throws(SuggestionStoreError) {
                for pin in pins {
                    try store.setPin(
                        pin.productID,
                        for: productsItemKey(room: state.roomSlug, variant: state.variant, itemID: pin.itemID),
                        keepingItems: kept)
                }
            } catch {
                products?.problem = error.description
                return
            }
            rebuildProductPlan()
        }

        /// Not Interested: the product hidden under the layout's profile, as Suggest… dismisses, and the plan built
        /// again without it.
        func dismissProduct(_ productID: String) {
            guard let state = products, !state.awaitsPlan, let store = suggestionStore, let layout = session?.layout
            else { return }
            cancelSizeRead(productID)
            do throws(SuggestionStoreError) {
                try store.dismiss(productID: productID, profileID: StudioModel.profile(for: layout, in: playbook)?.id)
            } catch {
                products?.problem = error.description
                return
            }
            rebuildProductPlan()
        }

        /// Every product a row shows: its proposal and alternates, its nearest, and those whose size is unknown.
        nonisolated static func candidates(of row: ProductPlanRow) -> [SuggestionCandidate] {
            switch row.content {
            case .proposal(let proposal): [proposal.chosen] + proposal.alternates + row.sizeUnknown
            case .gap(.noneWithinTolerance(let nearest)): [nearest] + row.sizeUnknown
            case .gap, .piece: row.sizeUnknown
            }
        }

        /// Import: the product's page started as an import row that remembers the row's items, as Suggest…'s Import
        /// does; Use for… then puts the saved piece on every one of them. Nothing starts while the product is already
        /// importing for them, so a second click never starts a second paid question. The mode stays open.
        func importProduct(_ productID: String, row rowID: String) {
            guard let state = products, let row = actionableRow(rowID), let item = importItem(productID, in: row),
                !isImporting(item)
            else { return }
            startImport(item, now: state.now)
        }

        private func startImport(_ item: ImportAllItem, now: Date) {
            guard let url = URL(string: item.candidate.product.pageURL) else { return }
            guard listingServices != nil else {
                notice = Notice(message: "Importing a product needs Drawing Room's listing services.")
                return
            }
            let target = SuggestionTarget(
                roomSlug: item.roomSlug, variant: item.variant, itemID: item.itemIDs[0],
                otherItemIDs: Array(item.itemIDs.dropFirst()))
            let origin = SuggestionOrigin.make(from: item.candidate, registry: sourceRegistry(), now: now)
            guard let id = startListing(url: url, name: item.candidate.product.name) else { return }
            updateListingRow(id) {
                $0.target = target
                $0.origin = origin
                $0.thumbnail = item.thumbnail
            }
        }

        /// Whether the product is already importing for the row's items, so its Import is off and reads "Importing".
        func isImportingProduct(_ productID: String, row rowID: String) -> Bool {
            presentRow(rowID).flatMap { importItem(productID, in: $0) }.map(isImporting) ?? false
        }

        /// What Import on `productID` in `row` would start; `nil` when the row does not show it.
        private func importItem(_ productID: String, in row: ProductPlanRow) -> ImportAllItem? {
            guard let state = products,
                let candidate = StudioModel.candidates(of: row).first(where: { $0.product.id == productID })
            else { return nil }
            return ImportAllItem(
                roomSlug: state.roomSlug, variant: state.variant, rowID: row.id, itemIDs: row.itemIDs,
                candidate: candidate, thumbnail: state.thumbnails[productID])
        }

        /// Whether `item`'s product is already importing for its first item: the same page, by its canonical address
        /// (`ProductIdentifier.canonicalURL`), in a row that has not failed.
        private func isImporting(_ item: ImportAllItem) -> Bool {
            guard let page = ProductIdentifier.canonicalURL(item.candidate.product.pageURL) else { return false }
            return listingRows.contains { listing in
                if case .failed = listing.phase { return false }
                guard let target = listing.target, target.roomSlug == item.roomSlug, target.variant == item.variant,
                    target.itemIDs.contains(item.itemIDs[0])
                else { return false }
                // Unwrapped: compared directly, the name would mean the enum's case, which normalizes nothing.
                guard let started = ProductIdentifier.canonicalURL(listing.url.absoluteString) else { return false }
                return started == page
            }
        }

        /// The proposal rows Import All would start, which the view keeps while it asks: each row whose product is not
        /// already importing for its items. A row with a piece has no proposal. None while the plan shown is out of
        /// date; a build after a size read leaves them as they are (decision 1232).
        var importAllRows: [ImportAllItem] {
            guard let state = products, let plan = state.plan, !state.awaitsPlan else { return [] }
            return plan.rows.compactMap { row in
                guard case .proposal(let proposal) = row.content else { return nil }
                let item = ImportAllItem(
                    roomSlug: state.roomSlug, variant: state.variant, rowID: row.id, itemIDs: row.itemIDs,
                    candidate: proposal.chosen, thumbnail: state.thumbnails[proposal.chosen.product.id])
                return isImporting(item) ? nil : item
            }
        }

        var importAllCount: Int { importAllRows.count }

        /// Import All: asks once, about the rows it would start then; nothing starts until the answer.
        func askToImportAll() {
            let rows = importAllRows
            guard !rows.isEmpty else { return }
            products?.importAllAsked = rows
            products?.importAllAskedCount = rows.count
        }

        func cancelImportAll() {
            products?.importAllAsked = nil
        }

        /// The question answered yes: starts exactly the rows it counted.
        func confirmImportAll(_ asked: [ImportAllItem]) {
            products?.importAllAsked = nil
            importAllProducts(asked)
        }

        /// Import All, called only after the view's one question, with the rows it asked about (`importAllRows` then):
        /// one import per product asked about, whatever the plan proposes since, for the items still in the layout with
        /// no piece, and none already importing (decision 1231). Each paid generation inside it is still confirmed with
        /// its price, at most three at once (`GenerationLine`).
        func importAllProducts(_ asked: [ImportAllItem]) {
            guard let state = products, let layout = session?.layout else { return }
            for var item in asked where item.roomSlug == state.roomSlug && item.variant == state.variant {
                item.itemIDs.removeAll { id in layout.item(id).map { $0.pieceID != nil } ?? true }
                guard !item.itemIDs.isEmpty, !isImporting(item) else { continue }
                startImport(item, now: state.now)
            }
        }

        /// The step's name: "Resize armchair-1 and reading-chair-1 to Made-Up Chair".
        nonisolated static func resizeStepName(itemIDs: [String], product: String) -> String {
            let items =
                switch itemIDs.count {
                case 0: "items"
                case 1: itemIDs[0]
                case 2: "\(itemIDs[0]) and \(itemIDs[1])"
                default: "\(itemIDs[0]) and \(itemIDs.count - 1) more"
                }
            return "Resize \(items) to \(product)"
        }

        /// Resize to Fit It, only on the owner's click: the row's offered resizes as one undoable step (decision 1228),
        /// named for the product; a single item's keeps `EditSession`'s own name for one operation (decision 622). It
        /// waits for the plan of a changed layout, not for a build after a size read.
        func resizeToProduct(row rowID: String) async {
            guard let row = actionableRow(rowID),
                case .offered(let operations, _, _)? = row.resize,
                case .gap(.noneWithinTolerance(let nearest)) = row.content
            else { return }
            await apply(
                operations, named: StudioModel.resizeStepName(itemIDs: row.itemIDs, product: nearest.product.name))
        }

        /// The room budget typed into Products: dollars, kept for the layout, or cleared when empty; anything else is
        /// refused with words and nothing changes. It marks the total's excess and filters nothing (decision 1220).
        func setProductsRoomBudget(_ text: String) {
            guard var state = products, let store = suggestionStore else { return }
            state.roomBudgetText = text
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            let budget: Money?
            if trimmed.isEmpty {
                budget = nil
            } else if let amount = SuggestionSheetText.dollars(trimmed), amount > 0 {
                budget = Money(amount: amount, currency: "USD")
            } else {
                state.budgetProblem = "Type a budget in dollars, such as 6,000."
                products = state
                return
            }
            do throws(SuggestionStoreError) {
                try store.setRoomBudget(budget, for: productsLayoutKey(room: state.roomSlug, variant: state.variant))
            } catch {
                state.budgetProblem = error.description
                products = state
                return
            }
            state.budgetProblem = nil
            products = state
            rebuildProductPlan()
        }

        /// Whether the shopping list may be exported: Products shows the layout's own plan.
        var canExportShoppingList: Bool { products.map { $0.plan != nil && !$0.awaitsPlan } ?? false }

        /// Writes the plan's shopping list to `ATELIER_DATA_DIR/exports/shopping/<room>-<variant>.md` and `.csv`, and,
        /// given a file the save panel chose, there too with its `.csv` beside it (decision 1229). Off the main actor.
        /// `dataDirectory` stands in for the one the suggestion index is in, which a launch's script keeps in a
        /// temporary folder (decision 1235).
        func exportShoppingList(to markdown: URL?, dataDirectory: URL? = nil) async {
            guard let state = products, let plan = state.plan, let store = suggestionStore else { return }
            let registry = sourceRegistry()
            let list = ShoppingList.make(
                plan: plan, roomSlug: state.roomSlug, variant: state.variant, registry: registry, now: state.now)
            let data = ShoppingList.fileURLs(
                dataDirectory: dataDirectory ?? store.root.deletingLastPathComponent(), roomSlug: state.roomSlug,
                variant: state.variant)
            var targets = [data]
            if let markdown {
                targets.append((markdown, markdown.deletingPathExtension().appendingPathExtension("csv")))
            }
            let written = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    for target in targets { try list.write(markdown: target.markdown, csv: target.csv) }
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if let written {
                notice = Notice(message: "The shopping list could not be written: \(written)")
            } else {
                let shown = targets.last?.markdown ?? data.markdown
                notice = Notice(message: "Wrote the shopping list to \(shown.path).", revealedFile: shown)
            }
        }
    }
#endif
