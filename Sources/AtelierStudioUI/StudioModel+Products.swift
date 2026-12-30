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
            /// Whether the plan shown is older than the layout or the owner's last choice, so Import All, the shopping
            /// list and every row's Import, Pin, Not Interested and Resize to Fit It wait for the next one (decision 1233). A
            /// build after a size read alone leaves it off: the plan shown still holds (decision 1232).
            var awaitsPlan = true
            /// A size was kept while a build was under way: one more build follows it (decision 1232).
            var rebuildsForSizes = false
            var problem: String?
            /// Why the last pin or dismissal could not be written, kept past the plan built after it (decision 1761).
            var choiceProblem: String?
            var selectedRowID: String?
            /// The row the list scrolls to, for a screenshot of one below the first (decision 1235).
            var revealedRowID: String?
            /// The alternates shown in full, by `alternateKey(row:product:)`; the rest are one line each.
            var expanded: Set<String> = []
            /// The rows whose size-unknown products are shown.
            var shownSizeUnknown: Set<String> = []
            /// Whether the products marked Not Interested are shown (decision 2100).
            var showsDismissed = false
            /// What Import All asks about while its question is up: what it starts on a yes (decision 1233).
            var importAllAsked: [ImportAllItem]?
            /// How many rows Import All last asked about, kept while its question goes away, so its title does not
            /// change.
            var importAllAskedCount = 0
            /// Whether the room budget's field has focus, so the Edit menu's Undo, Redo and Delete go to its text. It
            /// goes with the state, so leaving Products with the field focused leaves nothing behind (decision 1233).
            var isEditingBudget = false
            /// The profile the plan was ranked under, and the pieces' closest one when the layout names none.
            var profile: DesignProfile?
            var piecesProfile: DesignProfile?
            /// The products shown as out of date (decision 1868).
            var outOfDate: Set<String> = []
            /// Which catalogs of the plan were not fetched lately, in words; `nil` with none.
            var outOfDateLine: String?
            /// The footer: every credit the products shown require, once; `nil` with none shown.
            var footer: String?
            /// The thumbnail each product shown may load, by product ID, under `SuggestionThumbnailPolicy`.
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            /// The size-unknown products a read on its own may load (decision 1232).
            var autoReadable: Set<String> = []
            /// Why `page-sizes.json` could not be read; no page is read on its own meanwhile (decision 1130).
            var pageSizesProblem: String?
            /// Why `plans.json` could not be read: the plan was built without pins (decision 1221).
            var pinsProblem: String?
            /// The room budget as typed, kept until it reads.
            var roomBudgetText = ""
            var budgetProblem: String?
            /// The time the plan was read at, which decides what is out of date.
            var now = Date()
            /// The credit each product shown requires, by product ID (decision 951): the plan's proposals' credits, and
            /// those of the nearest products and the size-unknown ones, which the plan does not credit.
            var credits: [String: [String]] = [:]

            static func alternateKey(row: String, product: String) -> String { "\(row)/\(product)" }

            /// What a product's row reads besides the candidate.
            func rowContext(_ productID: String, isOutOfDate: Bool) -> SuggestionRowContext {
                SuggestionRowContext(
                    profile: profile, isOutOfDate: isOutOfDate, now: now, credits: credits[productID] ?? [])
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
            /// Products opened on the layout: built at once.
            case opening
            /// The layout, the room, the pieces, the installed catalogs, or a pin, dismissal or budget changed: the
            /// build under way is out of date, and the next waits `productsEditDelay` for another change.
            case change
            /// A size was read from a page: the plan shown still holds, and so does the build under way.
            case sizeRead
        }

        /// The layout and the room a plan was built from.
        struct ProductsSource: Equatable, Sendable {
            var room: Room
            var layout: Layout

            init(room: Room, layout: Layout) {
                self.room = room
                self.layout = layout
            }

            init(_ session: EditSession) {
                self.init(room: session.room.room, layout: session.layout)
            }
        }

        /// What one build reads and makes, off the main actor.
        struct ProductPlanBuild: Sendable {
            var plan: ProductPlan
            var source: ProductsSource
            /// The names of the products whose pins are to be deleted, for those the index still lists.
            var stalePinNames: [String: String] = [:]
            var pinsProblem: String?
            var thumbnails: [String: SuggestionThumbnailRequest] = [:]
            var credits: [String: [String]] = [:]
            /// The size-unknown products a read on its own may load.
            var autoReadable: Set<String> = []
            var pageSizesProblem: String?
            var outOfDate: Set<String> = []
            var outOfDateLine: String?
            var footer: String?
            var profile: DesignProfile?
            var piecesProfile: DesignProfile?
            var now: Date
        }

        /// How long a build waits after a change before it reads anything, so a run of edits, such as an arrow key
        /// held, costs one build.
        nonisolated static let productsEditDelay: Duration = .milliseconds(200)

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
            rebuildProductPlan(after: .opening)
        }

        /// Products as it opens on a layout: no plan yet, and the layout's own budget in the field.
        private func openingProductsState(room: String, variant: String, store: SuggestionStore) -> ProductsState {
            var state = ProductsState(roomSlug: room, variant: variant)
            if let budget = roomBudget(for: productsLayoutKey(room: room, variant: variant), in: store) {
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
            // The question over Products goes with it; a preview already in the room stays (decision 1891).
            if productPreview?.phase == .asking { endProductPreview() }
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
            releaseProductCache()
        }

        /// Lets the decoded index go once Products and Suggest… are closed and no card waits for its products.
        func releaseProductCache() {
            if products == nil, suggestionSheet == nil, cardProductsTask == nil { productCache.drop() }
        }

        /// The installed catalogs changed, or their terms (decision 1231): reads on their own stop, since the plan
        /// shown may list products no longer shown, and start again for the plan built anew; the run's cards follow.
        func productsCatalogsChanged() {
            if products != nil {
                if case .products? = autoSizeRead.scope { stopAutoSizeReads() }
                rebuildProductPlan()
            }
            rebuildCardProducts()
        }

        /// The style products are ranked and dismissed under: the layout's, or `nil` when it has none or has the profile
        /// of learned targets alone, which no product is judged against (decision 1242).
        func productsProfile(for layout: Layout) -> DesignProfile? {
            profile(for: layout).flatMap { $0.isLearnedOnly ? nil : $0 }
        }

        /// The playbook was read again and the profiles named in `changed` are others now: the plan of a layout under
        /// one of them is built again, and so are the run's cards (decision 1250).
        func recheckProducts(profilesChanged changed: Set<String>) {
            if products != nil, session?.layout.provenance.profileID.map(changed.contains) == true {
                rebuildProductPlan()
            }
            rebuildCardProducts()
        }

        /// Forgets the pins and the budgets of a deleted layout, or of every layout of a deleted room, off the main
        /// actor and after every choice asked for before; a file that cannot be written is left, and the deletion stands
        /// (decisions 1220, 1221, 1485 and 1761).
        func forgetProductChoices(room: String, variant: String? = nil) async {
            guard let store = suggestionStore else { return }
            let house = house.url.lastPathComponent
            await writeChoice(.other, in: store) { store in
                store.forgetChoices(house: house, room: room, variant: variant)
            }.value
        }

        /// The active layout or its room changed (a committed edit, an undo or a redo, another variant chosen, the
        /// layout read again from disk, or the room answered or read again): the plan is built again for it. Another
        /// layout's rows go at once, since they would act on the one now shown; the same layout's stay, acting on
        /// nothing until its plan lands (decision 1233). With no session left to build from, Products is left.
        func productsLayoutChanged() {
            productPreviewLayoutChanged()
            guard mode == .products, products != nil else { return }
            guard let openRoom, let activeVariant, let store = suggestionStore, session != nil else {
                return leaveProducts()
            }
            var cause = ProductPlanRebuild.change
            if products?.roomSlug != openRoom.slug || products?.variant != activeVariant {
                // The budget's field stays in the header, so its focus does too.
                let isEditingBudget = products?.isEditingBudget == true
                products = openingProductsState(room: openRoom.slug, variant: activeVariant, store: store)
                products?.isEditingBudget = isEditingBudget
                cause = .opening
            }
            // Another layout is another opening: its reads start when its plan lands (decision 1232).
            let scope = SizeReadScope.products(roomSlug: openRoom.slug, variant: activeVariant)
            if autoSizeRead.scope != scope {
                stopAutoSizeReads()
                autoSizeRead.reset(scope: scope)
            }
            rebuildProductPlan(after: cause)
        }

        /// Builds the plan off the main actor; it lands only for the same generation, room and variant. On landing, the
        /// pins that no longer hold are deleted. A change cancels the build under way, and waits `productsEditDelay`
        /// before it reads anything, so a run of edits costs one build; the plan shown acts on nothing from the change
        /// on. A size read waits for the build under way, so sizes kept faster than plans build never keep every plan
        /// from landing (decision 1232). It reads the pins, budgets and dismissals once those asked for are written
        /// (decision 1761).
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
            if cause != .sizeRead { state.awaitsPlan = true }
            products = state
            let context = productPlanContext(
                room: openRoom.room, slug: openRoom.slug, variant: state.variant, layout: layout, store: store,
                thumbnails: true)
            let sleep = cause == .change ? productsEditSleep : nil
            let choices = choicesTask
            productsTask = Task.detached(priority: .userInitiated) { [weak self] in
                if let sleep {
                    // Canceled by the next change, or by leaving Products.
                    guard (try? await sleep(StudioModel.productsEditDelay)) != nil else { return }
                }
                await choices?.value
                let built: Result<ProductPlanBuild, SuggestionStoreError>
                do throws(SuggestionStoreError) {
                    guard let build = try StudioModel.buildProductPlan(context) else { return }
                    built = .success(build)
                } catch {
                    built = .failure(error)
                }
                guard !Task.isCancelled else { return }
                await self?.receiveProductPlan(
                    built, generation: generation, slug: context.slug, variant: context.variant)
            }
        }

        /// Takes a build that ended, dropped unless it is the latest one asked for, over the room and variant shown.
        func receiveProductPlan(
            _ built: Result<ProductPlanBuild, SuggestionStoreError>, generation: Int, slug: String, variant: String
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
                state.outOfDate = build.outOfDate
                state.outOfDateLine = build.outOfDateLine
                state.footer = build.footer
                state.profile = build.profile
                state.piecesProfile = build.piecesProfile
                state.autoReadable = build.autoReadable
                state.pageSizesProblem = build.pageSizesProblem
                state.pinsProblem = build.pinsProblem
                state.now = build.now
                state.problem = nil
                showProducts(build.plan, onCardOf: variant, room: slug, builtFrom: build.source)
                if build.plan.dismissed.isEmpty { state.showsDismissed = false }
                if let selected = state.selectedRowID, !build.plan.rows.contains(where: { $0.id == selected }) {
                    state.selectedRowID = nil
                }
                removeStalePins(of: build, room: slug, variant: variant)
            case .failure(let error):
                state.plan = nil
                state.showsDismissed = false
                state.thumbnails = [:]
                state.credits = [:]
                state.outOfDate = []
                state.outOfDateLine = nil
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

        /// Deletes the pins `build` found no longer hold, off the main actor, and says which: the product is no longer
        /// in the index, or does not fit its item (decision 1231). A pin set again meanwhile stays.
        private func removeStalePins(of build: ProductPlanBuild, room: String, variant: String) {
            guard let store = suggestionStore, !build.plan.stalePins.isEmpty else { return }
            let pins = build.plan.stalePins
            let layout = productsLayoutKey(room: room, variant: variant)
            writeChoice(.other, in: store) { store throws(SuggestionStoreError) in
                try store.removePins(pins, of: layout)
            } then: { model, result in
                switch result {
                case .success(let removed):
                    // A notice that offers to read the layout again is not put away for this one.
                    guard !removed.isEmpty, model.notice?.offersReload != true else { return }
                    model.notice = Notice(
                        message: removed.sorted { $0.key < $1.key }.map { itemID, productID in
                            ProductPlanText.pinRemoved(
                                product: build.stalePinNames[productID] ?? productID, itemID: itemID,
                                isListed: build.stalePinNames[productID] != nil)
                        }.joined(separator: " "))
                case .failure(let error):
                    if model.products?.roomSlug == room, model.products?.variant == variant {
                        model.products?.problem = error.description
                    }
                }
            }
        }

        /// Waits until the plan's build ends, its wait after a change, the choices it waits for, the pins it deletes
        /// and a build started meanwhile included; for tests and screenshots.
        func waitForProductPlan() async {
            while true {
                let generation = productsGeneration
                await productsTask?.value
                await choicesTask?.value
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
            var cache: SuggestionProductCache
            var house: String
            var pieces: [Piece]
            var tastePieces: [Piece]
            var profile: DesignProfile?
            var fitProfile: DesignProfile?
            var piecesProfile: DesignProfile?
            var fitCheck: ProductFitChecking
            var hosts: SuggestionThumbnailHostLookup?
            var scripted: Bool
        }

        func productPlanContext(
            room: PreparedRoom, slug: String, variant: String, layout: Layout, store: SuggestionStore, thumbnails: Bool
        ) -> ProductPlanContext {
            let profile = productsProfile(for: layout)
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
                cache: productCache, house: house.url.lastPathComponent, pieces: pieces, tastePieces: tastePieces,
                profile: profile,
                fitProfile: self.profile(for: layout), piecesProfile: piecesProfile,
                fitCheck: pieceFitChecker,
                hosts: thumbnails
                    ? SuggestionThumbnailHostLookup(
                        plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent())) : nil,
                scripted: thumbnailBinding?.scripted ?? false)
        }

        /// Reads what `refreshSuggestions` reads, for every item at once, and builds the plan (decision 1225). Reads
        /// the index only: no page, no model. `nil` when its task was canceled, checked before and after the index is
        /// decoded and before each fit check.
        nonisolated static func buildProductPlan(_ context: ProductPlanContext) throws(SuggestionStoreError)
            -> ProductPlanBuild?
        {
            guard !Task.isCancelled else { return nil }
            let store = context.store
            let registry = SourceRegistry.loadInstalled(store: store)
            let now = Date()
            guard let indexed = try context.cache.products(of: store) else { return nil }
            let products = SuggestionSources.showable(indexed, registry: registry, now: now)
            let judgments = try store.judgments()
            let dismissed = try store.dismissed(profileID: context.profile?.id)
            let (pageSizes, pageSizesProblem) = store.pageSizesForMatching()
            let layoutKey = SuggestionLayoutKey(house: context.house, room: context.slug, variant: context.variant)
            let budgets = try store.budgets(for: layoutKey)
            let (pins, pinsProblem) = store.pinsForMatching(layoutKey)
            let plan = ProductPlanBuilder.build(
                ProductPlanInput(
                    room: context.room, layout: context.layout, variant: context.variant, pieces: context.pieces,
                    tastePieces: context.tastePieces, profile: context.profile, fitProfile: context.fitProfile,
                    piecesProfile: context.piecesProfile, products: products,
                    judgments: judgments, pageSizes: pageSizes, dismissed: dismissed, itemBudgets: budgets.items,
                    roomBudget: budgets.room, pins: pins, indexedIDs: Set(indexed.map(\.id)),
                    registry: registry, now: now),
                fitCheck: context.fitCheck)
            guard !Task.isCancelled else { return nil }
            let stale = Set(plan.stalePins.values)
            var build = ProductPlanBuild(
                plan: plan, source: ProductsSource(room: context.room.room, layout: context.layout),
                stalePinNames: Dictionary(
                    indexed.filter { stale.contains($0.id) }.map { ($0.id, $0.name) },
                    uniquingKeysWith: { first, _ in first }), pinsProblem: pinsProblem,
                pageSizesProblem: pageSizesProblem, profile: context.profile,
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
            // The hidden products are listed on their own, each with its credit, photo and price (decision 2100).
            let listed = shown + plan.dismissed.map(\.product).filter { !seen.contains($0.id) }
            for product in listed where build.credits[product.id] == nil {
                build.credits[product.id] = SuggestionAttribution.credits(
                    for: product, registry: registry)
            }
            build.outOfDateLine = SuggestionSheetText.outOfDate(
                SuggestionAttribution.outOfDateSources(of: shown, registry: registry, now: now))
            build.outOfDate = Set(
                listed.filter { SuggestionAttribution.isOutOfDate($0, now: now, registry: registry) }.map(\.id))
            if !shown.isEmpty {
                build.footer = SuggestionSheetText.footer(
                    sources: SuggestionAttribution.sourceNames(of: shown, registry: registry),
                    credits: SuggestionAttribution.footerCredits(
                        for: shown, registry: registry),
                    uncredited: SuggestionAttribution.uncreditedSources(in: shown, registry: registry))
            }
            build.autoReadable = SuggestionAutoSizeRead.readable(
                plan.rows.flatMap { $0.sizeUnknown.map(\.product) }, registry: registry)
            if let hosts = context.hosts {
                build.thumbnails = SuggestionThumbnailPolicy.requests(
                    for: listed, registry: registry, now: now, hosts: hosts, scripted: context.scripted)
            }
            return build
        }

        /// The plan of any room's layout, read and built off the main actor from the index alone, for a design run's
        /// card; the session's room and layout when the variant is open, else the stored ones. Deletes no pin. `nil`
        /// with no index written, when its task was canceled, or when the room, the layout or the index cannot be read:
        /// a failure shows as no line, since the card has no place for its words, and Products says what is wrong when
        /// it is opened.
        func productPlanSummary(room slug: String, variant: String) async -> ProductPlan? {
            guard let read = await productPlanSource(room: slug, variant: variant) else { return nil }
            return await productPlan(room: slug, variant: variant, from: read)
        }

        /// The room and the layout `productPlan` builds from: the open session's, else what the files hold now, never
        /// the room as this window last opened it, which an update or another Mac may have replaced (decision 1234).
        func productPlanSource(
            room slug: String, variant: String
        ) async -> (room: PreparedRoom, source: ProductsSource)? {
            guard let store = suggestionStore, store.hasIndex else { return nil }
            if let session = sessions[StudioModel.key(slug, variant)] {
                return (session.room, ProductsSource(session))
            }
            let house = house
            return await Task.detached(priority: .utility) { () -> (room: PreparedRoom, source: ProductsSource)? in
                do {
                    let project = try house.store(forRoom: slug)
                    let room = try PreparedRoom(try project.room())
                    return (room, ProductsSource(room: room.room, layout: try project.layout(variant: variant)))
                } catch {
                    return nil
                }
            }.value
        }

        /// The plan of what `productPlanSource` read.
        func productPlan(
            room slug: String, variant: String, from read: (room: PreparedRoom, source: ProductsSource)
        ) async -> ProductPlan? {
            guard let store = suggestionStore, !Task.isCancelled else { return nil }
            await choicesTask?.value
            guard !Task.isCancelled else { return nil }
            let context = productPlanContext(
                room: read.room, slug: slug, variant: variant, layout: read.source.layout, store: store,
                thumbnails: false)
            let building = Task.detached(priority: .utility) { try? StudioModel.buildProductPlan(context)?.plan }
            let plan = await withTaskCancellationHandler {
                await building.value
            } onCancel: {
                building.cancel()
            }
            releaseProductCache()
            return plan
        }

        // MARK: Acting on rows

        func productsItemKey(room: String, variant: String, itemID: String) -> SuggestionItemKey {
            SuggestionItemKey(house: house.url.lastPathComponent, room: room, variant: variant, itemID: itemID)
        }

        func productRow(_ rowID: String) -> ProductPlanRow? {
            products?.plan?.rows.first { $0.id == rowID }
        }

        /// The row a button acts on, its items those still in the layout; `nil` while the plan awaits a change, since
        /// the row may no longer hold, or with no item left (decision 1233).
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

        /// Clears the pin of one of the row's items alone, as one that has no effect (decision 1487), and builds again.
        func unpinProduct(item itemID: String, row rowID: String) {
            guard let row = actionableRow(rowID), row.itemIDs.contains(itemID) else { return }
            setPins([(itemID, nil)])
        }

        private func setPins(_ pins: [(itemID: String, productID: String?)]) {
            guard let state = products, let store = suggestionStore, let layout = session?.layout else { return }
            guard !isMovingHouse else {
                products?.choiceProblem = StudioModel.houseMoving
                return
            }
            let kept = Set(layout.items.map(\.id))
            let layoutKey = productsLayoutKey(room: state.roomSlug, variant: state.variant)
            products?.choiceProblem = nil
            writeChoice(.other, in: store) { store throws(SuggestionStoreError) in
                for pin in pins {
                    try store.setPin(pin.productID, for: layoutKey.item(pin.itemID), keepingItems: kept)
                }
            } then: { model, result in
                guard case .failure(let error) = result else { return }
                model.productChoiceFailed(error, room: state.roomSlug, variant: state.variant)
            }
            rebuildProductPlan()
        }

        /// Says why a pin or a dismissal was not written, while Products shows the layout it was for. The plan built
        /// after it reads the files as they are.
        private func productChoiceFailed(_ error: SuggestionStoreError, room: String, variant: String) {
            guard products?.roomSlug == room, products?.variant == variant else { return }
            products?.choiceProblem = error.description
        }

        /// Not Interested: the product hidden under the layout's profile, as Suggest… dismisses, and the plan built
        /// again without it.
        func dismissProduct(_ productID: String) {
            guard let state = products, !state.awaitsPlan, let store = suggestionStore, let layout = session?.layout
            else { return }
            let taste = state.plan?.rows.lazy.flatMap { StudioModel.candidates(of: $0) }
                .first { $0.product.id == productID }.flatMap { dismissalEvent(of: $0) }
            cancelSizeRead(productID)
            let profileID = productsProfile(for: layout)?.id
            let date = Date()
            products?.choiceProblem = nil
            writeChoice(.dismissal(productID: productID, profileID: profileID), in: store) {
                store throws(SuggestionStoreError) in
                try store.dismiss(productID: productID, profileID: profileID, date: date)
            } then: { model, result in
                switch result {
                case .success:
                    if let taste { model.recordDismissal(taste) }
                case .failure(let error):
                    model.productChoiceFailed(error, room: state.roomSlug, variant: state.variant)
                }
            }
            rebuildProductPlan()
        }

        /// Shows or hides the products marked Not Interested (decision 2100).
        func setDismissedProductsShown(_ shown: Bool) {
            products?.showsDismissed = shown
        }

        /// The first `count` products proposed marked Not Interested, one plan after another, and the list of them
        /// opened, for `--not-interested`.
        func markProductsNotInterested(_ count: Int) async {
            for _ in 0..<count {
                guard let row = products?.plan?.rows.first(where: { !StudioModel.candidates(of: $0).isEmpty }),
                    let first = StudioModel.candidates(of: row).first
                else { break }
                dismissProduct(first.product.id)
                await waitForProductPlan()
            }
            setDismissedProductsShown(true)
        }

        /// Show Again, as Suggest…'s: the dismissal taken back under the layout's profile, and the plan built again
        /// with the product in it.
        func showProductAgain(_ productID: String) {
            guard let state = products, !state.awaitsPlan, let store = suggestionStore, let layout = session?.layout,
                let candidate = state.plan?.dismissed.first(where: { $0.product.id == productID })
            else { return }
            products?.choiceProblem = nil
            writeShowAgain(candidate, profileID: productsProfile(for: layout)?.id, in: store) { model, error in
                model.productChoiceFailed(error, room: state.roomSlug, variant: state.variant)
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

        private func startImport(_ item: ImportAllItem, now: Date, inLine: Bool = false) {
            guard let url = URL(string: item.candidate.product.pageURL) else { return }
            guard listingServices != nil else {
                notice = Notice(message: "Importing a product needs Drawing Room's listing services.")
                return
            }
            let target = SuggestionTarget(
                roomSlug: item.roomSlug, variant: item.variant, itemID: item.itemIDs[0],
                otherItemIDs: Array(item.itemIDs.dropFirst()))
            let origin = SuggestionOrigin.make(from: item.candidate, registry: sourceRegistry(), now: now)
            guard let id = startListing(url: url, name: item.candidate.product.name, inLine: inLine) else {
                return
            }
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
                guard let started = listing.url.flatMap({ ProductIdentifier.canonicalURL($0.absoluteString) })
                else { return false }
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

        /// What Import All's question says of `count` imports: whether each page read asks a model and whether each
        /// saved piece's style is judged, as the owner's models are set (decision 1231).
        func importAllMessage(_ count: Int) -> String {
            ProductPlanText.importAllMessage(
                count, asksModel: pieceExtractor?.modelNames.isEmpty == false,
                judgesStyle: pieceStyleJudge != nil && chosenModelForJudging != nil)
        }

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
        /// no piece, and none already importing (decision 1231). At most three pages are read at once, the rest waiting
        /// their turn as rows (`pageReadLine`), and each paid generation inside it is still confirmed with its price,
        /// at most three at once.
        func importAllProducts(_ asked: [ImportAllItem]) {
            guard let state = products, let layout = session?.layout else { return }
            for var item in asked where item.roomSlug == state.roomSlug && item.variant == state.variant {
                item.itemIDs.removeAll { id in layout.item(id).map { $0.pieceID != nil } ?? true }
                guard !item.itemIDs.isEmpty, !isImporting(item) else { continue }
                startImport(item, now: state.now, inLine: true)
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
            guard !isMovingHouse else {
                products?.budgetProblem = StudioModel.houseMoving
                return
            }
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
            let key = productsLayoutKey(room: state.roomSlug, variant: state.variant)
            writeChoice(.budget(budget, key: key.key), in: store) { store throws(SuggestionStoreError) in
                try store.setRoomBudget(budget, for: key)
            } then: { model, result in
                guard case .failure(let error) = result, model.products?.roomSlug == key.room,
                    model.products?.variant == key.variant, model.pendingBudget(key.key) == nil
                else { return }
                model.products?.budgetProblem = error.description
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
