#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A designer or critique run as the window shows it: a card per call in the layout strip while its room is selected
    /// (decision 376).
    struct DesignRunState: Equatable {
        enum Kind: Equatable {
            case design
            case critique
        }

        struct Card: Identifiable, Equatable {
            /// The attempt's index in the request; 0 for a critique's one card.
            var id: Int
            var title: String
            var stage: Stage
            /// The layout it was saved as.
            var variant: String?
            /// What the saved layout's product plan comes to, "Products: 9 of 14 items, $6,240", once built; `nil` with
            /// no suggestion index (decision 1234).
            var products: String?
            /// Whether `products` is being built again for a changed layout, so the strip keeps the line's place.
            var awaitsProducts = false
            /// The layout and the room `products` was built from.
            var productsSource: StudioModel.ProductsSource?
        }

        enum Stage: Equatable {
            case queued
            case calling(since: Date)
            case solving
            case repairing
            case saved(isValid: Bool, score: Double)
            case failed(DesignFailure)
            case refused(String)
            case canceled
            case critic(call: Int, ofAtMost: Int)
            case chose(String)
            case choseNothing(String)

            /// Whether the card's call has ended.
            var isEnded: Bool {
                switch self {
                case .queued, .calling, .solving, .repairing, .critic: false
                case .saved, .failed, .refused, .canceled, .chose, .choseNothing: true
                }
            }
        }

        /// Tells this run from the next, so what was built for one never lands on another (decision 1234).
        let id = UUID()
        var kind: Kind
        var roomSlug: String
        /// The model's registry name.
        var modelName: String
        var cards: [Card]
        var isFinished = false
        var recordID: String?
        /// A critique's summary, once it ends.
        var critique: CritiqueSummary?

        /// Whether the run is a critique that ended with a review to show.
        var hasReview: Bool { kind == .critique && isFinished && critique != nil }
    }

    /// The Designer sheet's choices (decision 376).
    struct DesignerSheetState: Equatable {
        struct Style: Identifiable, Equatable {
            /// The profile's ID; `nil` is no style.
            var profileID: String?
            var title: String
            var isChecked: Bool
            var id: String { profileID ?? "none" }
        }

        /// The room it was opened over, whose brief it is.
        var roomSlug: String
        var brief: String
        var styles: [Style]
        var modelName: String
        var path: DesignPath = .intent
        /// Whether the active layout's locked pieces go into every brief.
        var keepsLockedPieces: Bool
        /// The active layout's locked items that stand in the room, and the pieces they stand on, which are kept as
        /// locked ones are (decision 1996).
        var lockedItems: [PlacedItem]
        /// How many of `lockedItems` are kept only because a locked one stands on them.
        var supportCount = 0
        /// The active layout's items in the room's closets, locked or not, which every run keeps (decision 1325).
        var closetItems: [PlacedItem] = []
        /// What the window calls the active layout.
        var layoutName: String
        var attachPlanImage = true
        /// Whether the designer asks the model to propose window coverings (decision 894).
        var suggestCoverings = true
        /// The owner's choice of "Consider the room's finishes and coverings", which the next sheet opens with.
        var considerAppearance = true
        /// Whether the designer asks the model to propose wall and floor finishes: off each time the sheet opens, since
        /// what a layout proposes is painted on the real walls in the headset (decision 1272).
        var suggestFinishes = false
        /// Whether the sheet shows the room's interview in place of its own fields (decision 2153).
        var showsInterview = false

        /// Whether the run's prompts carry the room's appearance, as the Consider box shows it: always when finishes are
        /// suggested, which leaves the owner's own choice as it was; setting it sets that choice.
        var sendsAppearance: Bool {
            get { considerAppearance || suggestFinishes }
            set { considerAppearance = newValue }
        }

        /// The checked styles, in the sheet's order; `nil` is no style.
        var checkedProfileIDs: [String?] {
            styles.filter(\.isChecked).map(\.profileID)
        }

        /// "<n> model calls: one per style".
        var callCountLine: String {
            let count = checkedProfileIDs.count
            return "\(count) model call\(count == 1 ? "" : "s"): one per style"
        }

        /// What keeps Start off, in words; `nil` when the run may start.
        func missing(tally: Result<CallTally, CallTallyError>?, openRoom: String?) -> String? {
            // Another Mac deleted it, and the window shows another room.
            if openRoom != roomSlug { return "The room this was opened for is no longer open." }
            if brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a brief first." }
            if checkedProfileIDs.isEmpty { return "Check at least one style." }
            if modelName.isEmpty { return "Choose a model." }
            switch tally {
            case nil:
                return "Reading the ledger…"
            case .failure(let error):
                return "The ledger cannot be read: \(error.description)"
            case .success(let tally) where tally.remaining < checkedProfileIDs.count:
                return "This launch may make \(tally.remaining) more model call\(tally.remaining == 1 ? "" : "s"), "
                    + "and this run needs \(checkedProfileIDs.count)."
            case .success:
                return nil
            }
        }
    }

    /// The Critique sheet's choices (decision 376).
    struct CritiqueSheetState: Equatable {
        struct Candidate: Identifiable, Equatable {
            var variant: String
            var profileID: String?
            /// The plain score, as the result sheet shows it (decision 384).
            var score: Double
            var isValid: Bool
            var isChecked: Bool
            var id: String { variant }
        }

        var candidates: [Candidate]
        var brief: String
        var modelName: String
        var rounds = 3
        var attachPlanImages = true
        /// Whether the reviews and the choice are told the room's finishes and coverings, the Designer sheet's own
        /// remembered choice (decision 1272).
        var considerAppearance = true

        var checked: [String] {
            candidates.filter(\.isChecked).map(\.variant)
        }

        /// The most calls the critique makes: a review of each per round, and the choice.
        var mostCalls: Int {
            CritiqueCall.mostCalls(candidates: checked.count, rounds: rounds)
        }

        /// What keeps Start off, in words; `nil` when the critique may start.
        func missing(tally: Result<CallTally, CallTallyError>?) -> String? {
            if !CritiqueJob.candidateRange.contains(checked.count) { return "Check two to six layouts." }
            if brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a brief first." }
            if modelName.isEmpty { return "Choose a model." }
            switch tally {
            case nil:
                return "Reading the ledger…"
            case .failure(let error):
                return "The ledger cannot be read: \(error.description)"
            case .success(let tally) where tally.remaining < mostCalls:
                return "This launch may make \(tally.remaining) more model call\(tally.remaining == 1 ? "" : "s"), "
                    + "and this critique may need \(mostCalls)."
            case .success:
                return nil
            }
        }
    }

    extension StudioModel {
        /// Whether a designer run may start: a layout of a room is open in `.edit`, the services have a designer, no
        /// run is under way, and the terms of `canChangeStyle` hold with no other sheet up (decision 376).
        var canDesign: Bool {
            designer != nil && designBlock == nil
        }

        /// Whether a critique may start: as `canDesign`, with a critic, in `.edit` or `.compareAll`, with two layouts.
        var canCritique: Bool {
            critic != nil && critiqueBlock == nil
        }

        /// The designer's own sheets, so the one asking does not count itself.
        enum DesignerSheetKind {
            case designer
            case critique
        }

        /// Why Designer… is off, for its help; `nil` when it is on.
        var designBlock: String? {
            designBlock(besides: nil)
        }

        /// Why Critique… is off, for its help; `nil` when it is on.
        var critiqueBlock: String? {
            critiqueBlock(besides: nil)
        }

        /// Whether Model Calls… may open: the services read the ledger, and no other sheet is up (decision 383).
        var canShowModelCalls: Bool {
            calls != nil && sheetBlock(besides: nil) == nil
        }

        /// `designBlock`, not counting the sheet `own`, which Start reads with its own sheet still up.
        private func designBlock(besides own: DesignerSheetKind?) -> String? {
            if designer == nil { return "No models are connected." }
            if let run = designRun, !run.isFinished { return "A run is under way; stop it or wait for it to end." }
            if session == nil { return "Open a layout first." }
            switch mode {
            case .edit: break
            case .compareAll: return "Leave Compare All first."
            case .products: return "Leave Products first."
            case .importing: return "Leave the import first."
            }
            return sheetBlock(besides: own)
        }

        /// `critiqueBlock`, not counting the sheet `own`.
        private func critiqueBlock(besides own: DesignerSheetKind?) -> String? {
            if critic == nil { return "No models are connected." }
            if let run = designRun, !run.isFinished { return "A run is under way; stop it or wait for it to end." }
            if openRoom == nil { return "Open a room first." }
            if mode == .importing { return "Leave the import first." }
            if variants.count < 2 { return "A critique needs two layouts of the room." }
            if mode == .edit { return sheetBlock(besides: own) }
            if isMovingHouse { return StudioModel.houseMoving }
            return isSheetUp(besides: own) ? "Close the open sheet first." : nil
        }

        /// What else holds the window: the house being moved, a drag, a sheet, an answer being written.
        func sheetBlock(besides own: DesignerSheetKind?) -> String? {
            if isMovingHouse { return StudioModel.houseMoving }
            if isDragging { return "Finish the drag first." }
            if repairProposal != nil || improvementProposal != nil || isRepairing || isImproving {
                return "Close the Repair or Improve sheet first."
            }
            // AppKit shows one sheet at a time, and a second asked for while one is up would appear once the first
            // closes (decision 383).
            if isSheetUp(besides: own) { return "Close the open sheet first." }
            if isAnswering { return "Wait for the answer to be written." }
            return nil
        }

        /// The design profiles offered as styles, by title, then No style. The owner's personal profile rides in every
        /// prompt (decision 235) and the generators look a style up among the playbook's design profiles, so it is not
        /// offered (decision 376).
        var designStyles: [DesignProfile] {
            (playbook?.profiles ?? []).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
        }

        /// A style's title: the profile's, "Your taste" for the owner's own (decision 1496), "No style" for
        /// none, or the ID when the playbook does not hold it.
        func styleTitle(_ profileID: String?) -> String {
            guard let profileID else { return "No style" }
            return styleChoices.first { $0.id == profileID }.map { PieceStyleText.title(of: $0, starts: true) }
                ?? profileID
        }

        /// Opens the Designer sheet with its defaults: the active layout's style checked, else No style; the first
        /// model; the intent path; the active layout's locked pieces, and what they stand on, kept when it has any; the
        /// plan shown to the model;
        /// window coverings suggested; the room's appearance considered as the last run was, and no finishes suggested
        /// (decision 1272). Reads the tally again.
        func openDesigner() {
            guard canDesign, let session, let activeVariant, let openRoomSlug = openRoom?.slug else { return }
            let active = session.layout.provenance.profileID
            let offered = designStyles
            let checkedID = offered.contains { $0.id == active } ? active : nil
            var styles = offered.map {
                DesignerSheetState.Style(profileID: $0.id, title: $0.title, isChecked: $0.id == checkedID)
            }
            styles.append(.init(profileID: nil, title: "No style", isChecked: checkedID == nil))
            let split = ClosetRegions.split(session.layout, in: session.room.room)
            // A locked lamp without its table would hang in the air in every result (decision 1996).
            let lockedIDs = Set(split.room.items.filter(\.locked).map(\.id))
            let tolerance = session.room.constants.restingTolerance
            let locked = split.room.items.filter { item in
                item.locked
                    || !lockedIDs.isDisjoint(with: Resting.riders(of: item.id, in: split.room, tolerance: tolerance))
            }.map { item in
                var kept = item
                kept.placedBy = .user
                kept.locked = true
                return kept
            }
            designerSheet = DesignerSheetState(
                roomSlug: openRoomSlug, brief: designBriefs[openRoomSlug] ?? "", styles: styles,
                modelName: modelChoices.first?.name ?? "",
                keepsLockedPieces: !locked.isEmpty,
                lockedItems: locked, supportCount: locked.count - lockedIDs.count,
                closetItems: split.closets.flatMap(\.items), layoutName: layoutName(activeVariant),
                considerAppearance: considersAppearance)
            Task { await refreshTally() }
        }

        /// The models the sheets offer.
        var modelChoices: [ModelChoice] {
            calls?.modelChoices ?? []
        }

        /// Reads the ledger's tally again.
        func refreshTally() async {
            guard let calls else {
                callTally = nil
                return
            }
            do throws(CallTallyError) {
                callTally = .success(try await calls.tally())
            } catch {
                callTally = .failure(error)
            }
        }

        func dismissDesigner() {
            keepBrief()
            designerSheet = nil
            interviewThumbnails.cancelAll()
        }

        /// Keeps the sheet's brief for the next time it opens over the room, until the app quits (decision 1649).
        private func keepBrief() {
            guard let designerSheet, rooms.contains(where: { $0.id == designerSheet.roomSlug }) else { return }
            designBriefs[designerSheet.roomSlug] = designerSheet.brief
        }

        /// Starts the run the Designer sheet describes, closing the sheet. The run carries on when another room is
        /// selected; its layouts are added to the strip as they land, when their room is shown.
        func startDesign() async {
            // Once a quit has begun no model call starts (decision 1505).
            guard !isStoppingToQuit, let sheet = designerSheet,
                sheet.missing(tally: callTally, openRoom: openRoom?.slug) == nil,
                designBlock(besides: .designer) == nil,
                let designer, let openRoom, openRoom.slug == sheet.roomSlug
            else { return }
            // Another Mac's deletion of the room waits for the sheet to close (decision 756), so it is looked for here:
            // no call is made for a room that is gone.
            guard (try? house.store(forRoom: openRoom.slug)) != nil else {
                dismissDesigner()
                return
            }
            keepBrief()
            designerSheet = nil
            rememberConsidersAppearance(sheet.considerAppearance)
            let kept = sheet.keepsLockedPieces ? sheet.lockedItems : []
            // The kept pieces' styles go into every call's prompt (decision 1065).
            let request = DesignRequest(
                roomSlug: openRoom.slug, briefText: sheet.brief, profileIDs: sheet.checkedProfileIDs,
                modelName: sheet.modelName, path: sheet.path, keptItems: kept, closetItems: sheet.closetItems,
                attachPlanImage: sheet.attachPlanImage,
                includeCoverings: sheet.suggestCoverings, keptPieces: keptPieceNotes(for: kept),
                suggestFinishes: sheet.suggestFinishes)
            designRun = DesignRunState(
                kind: .design, roomSlug: openRoom.slug, modelName: sheet.modelName,
                cards: request.profileIDs.enumerated().map { index, profileID in
                    .init(id: index, title: styleTitle(profileID), stage: .queued)
                })
            let profiles = Dictionary(
                StudioModel.profiles(in: playbook).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let store = openRoom.store
            let room = openRoom.room
            let library = DesignRunLibrary(house: house)
            let playbook = playbook
            let now = designClock
            let timeZone = designTimeZone
            // Read while the cards wait. A design starts as the room, whatever the active layout proposes, so the notes
            // are the room's (decision 1272).
            let notes =
                sheet.sendsAppearance
                ? Task { await appearanceNotes(room: room.room, layout: nil, keptItems: kept) } : nil
            let dress = request.includeCoverings ? coveringDresser() : nil
            let (events, sink) = AsyncStream.makeStream(of: DesignJobEvent.self)
            let job = Task.detached(priority: .userInitiated) {
                var request = request
                request.appearance = await notes?.value
                let record = await DesignJob.run(
                    request, room: room, store: store, library: library, designer: designer, playbook: playbook,
                    profiles: profiles, now: now, timeZone: timeZone, dress: dress,
                    progress: { sink.yield($0) })
                sink.finish()
                return record
            }
            runJob = job
            runTask = Task { [weak self] in
                // Not canceled by a stop: it drains every event, so the layouts saved after the stop are shown too.
                for await event in events {
                    await self?.apply(event)
                }
                _ = await job.value
                self?.finishRun()
            }
        }

        private func apply(_ event: DesignJobEvent) async {
            func set(_ index: Int, _ stage: DesignRunState.Stage, variant: String? = nil) {
                guard var run = designRun, run.cards.indices.contains(index) else { return }
                run.cards[index].stage = stage
                if let variant { run.cards[index].variant = variant }
                designRun = run
            }
            switch event {
            case .queued(let index, _): set(index, .queued)
            case .calling(let index, let since): set(index, .calling(since: since))
            case .solving(let index): set(index, .solving)
            case .repairing(let index): set(index, .repairing)
            case .saved(let index, let variant, let isValid, let score):
                set(index, .saved(isValid: isValid, score: score), variant: variant)
                if let slug = designRun?.roomSlug {
                    await addSavedVariant(variant, room: slug)
                    await addToComparison(variant, room: slug)
                }
                queueCardProducts(index, variant: variant)
            case .failed(let index, let failure):
                set(index, .failed(failure))
            case .refused(let index, let words): set(index, .refused(words))
            case .canceled(let index): set(index, .canceled)
            case .recordNotSaved(let words):
                notice = Notice(message: "The run's record could not be written: \(words)")
            case .finished(let recordID):
                designRun?.recordID = recordID
            }
        }

        private func finishRun() {
            designRun?.isFinished = true
            runTask = nil
            runJob = nil
            Task { await refreshTally() }
        }

        /// Stops the run: the calls in flight end their CLIs, and no other call starts. Results already returned are
        /// still saved (decision 373).
        func stopRun() {
            runJob?.cancel()
        }

        /// Takes a failed, refused or stopped card off the strip; a finished run's last card takes the run with it.
        func dismissRunCard(_ id: Int) {
            guard var run = designRun else { return }
            run.cards.removeAll { $0.id == id && $0.stage.isEnded }
            designRun = run.cards.isEmpty && run.isFinished ? nil : run
        }

        /// Clears a finished run's cards.
        func dismissRun() {
            guard designRun?.isFinished == true else { return }
            designRun = nil
            showsCritiqueResult = false
        }

        /// Returns once the run under way, if any, has ended and its events are applied; for tests and screenshots.
        func waitForRun() async {
            await runTask?.value
        }

        /// Returns once every card of the run has ended or is waiting on its model, and every saved layout is listed,
        /// unchanged for a second; at most twenty seconds. For `--design` screenshots, whose script can hold a call
        /// until it is stopped.
        func waitForRunToSettle() async {
            func settled() -> Bool {
                guard let run = designRun else { return true }
                if run.isFinished { return true }
                let listed = Set(variants.map(\.id))
                return run.cards.allSatisfy { card in
                    switch card.stage {
                    case .calling: true
                    case .saved: card.variant.map(listed.contains) ?? false
                    default: card.stage.isEnded
                    }
                }
            }
            for _ in 0..<200 {
                if settled() {
                    try? await Task.sleep(for: .seconds(1))
                    if settled() { return }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }

        /// The cards the strip shows: the run's, when its room is selected, less those whose layout the strip lists.
        var runCards: [DesignRunState.Card] {
            guard let run = designRun, run.roomSlug == selectedRoom else { return [] }
            let listed = Set(variants.map(\.id))
            return run.cards.filter { card in
                guard let variant = card.variant else { return true }
                return run.kind == .critique || !listed.contains(variant)
            }
        }

        /// An item of the layout strip: a layout, or a run's card.
        enum StripItem: Hashable {
            case variant(String)
            case runCard(Int)
        }

        /// Where the strip scrolls to show the run: the first of the run's layouts the strip lists, in the strip's
        /// order, else the first of its cards; `nil` with no run of the selected room's, and once the run has finished
        /// with no card left in the strip, every layout it made saved and listed, so a finished run does not pull the
        /// strip away from the active layout for the rest of the session. The run's layouts and cards follow every
        /// other layout, so in a room with more layouts than the strip shows they would be out of sight (decision 389).
        var runStripAnchor: StripItem? {
            guard let run = designRun, run.roomSlug == selectedRoom else { return nil }
            if run.isFinished, runCards.isEmpty { return nil }
            let runVariants = Set(run.cards.compactMap(\.variant))
            if let first = variants.first(where: { runVariants.contains($0.id) }) { return .variant(first.id) }
            return runCards.first.map { .runCard($0.id) }
        }

        /// The card that carries Stop: the first card the strip shows while the run is under way, so Stop stays in the
        /// strip after the first style's layout is listed and its card gives way.
        var stopCardID: Int? {
            guard let run = designRun, !run.isFinished else { return nil }
            return runCards.first?.id
        }

        // MARK: A saved card's products (decision 1234)

        /// Sums up a saved layout's products for its card, off the main actor and from the index alone. One layout at a
        /// time, since a run may save many at once and each build checks many products. The run does not wait for it.
        /// It takes the place of a build of the same card that is waiting or under way.
        private func queueCardProducts(_ cardID: Int, variant: String) {
            guard suggestionStore != nil, let run = designRun, run.kind == .design else { return }
            dropCardProducts(of: cardID)
            cardProductsQueue.append((cardID, variant))
            guard cardProductsTask == nil else { return }
            let slug = run.roomSlug
            cardProductsTask = Task { [weak self] in
                while let self, !Task.isCancelled {
                    guard !self.cardProductsQueue.isEmpty else {
                        self.cardProductsTask = nil
                        self.releaseProductCache()
                        return
                    }
                    let next = self.cardProductsQueue.removeFirst()
                    self.cardProductsBuilding = next.cardID
                    self.cardProductsSource = nil
                    // Products open on the layout is building the same plan, and its landing writes the line.
                    if let state = self.products, state.isBuilding, state.roomSlug == slug,
                        state.variant == next.variant
                    {
                        await self.waitForProductPlan()
                    }
                    var plan: ProductPlan?
                    if !Task.isCancelled, self.card(next.cardID)?.products == nil,
                        let read = await self.productPlanSource(room: slug, variant: next.variant)
                    {
                        // Kept while it builds, so the same layout and room read again start nothing.
                        if self.cardProductsBuilding == next.cardID { self.cardProductsSource = read.source }
                        plan = await self.productPlan(room: slug, variant: next.variant, from: read)
                    }
                    // Canceled when its run is dismissed or replaced (`dropCardProducts`).
                    guard !Task.isCancelled else { return }
                    // The layout changed again or was deleted meanwhile (`dropCardProducts(of:)`).
                    guard self.cardProductsBuilding == next.cardID else { continue }
                    let source = self.cardProductsSource
                    self.cardProductsBuilding = nil
                    self.cardProductsSource = nil
                    // A plan Products has landed meanwhile is the newer one; one of an older layout is never shown.
                    if let plan, let source, self.card(next.cardID)?.products == nil,
                        self.sessions[StudioModel.key(slug, next.variant)].map({ ProductsSource($0) == source }) ?? true
                    {
                        self.showProducts(plan, onCardOf: next.variant, room: slug, builtFrom: source)
                    }
                    self.changeCard(next.cardID) { $0.awaitsProducts = false }
                }
            }
        }

        private func card(_ cardID: Int) -> DesignRunState.Card? {
            designRun?.cards.first { $0.id == cardID }
        }

        private func changeCard(_ cardID: Int, _ change: (inout DesignRunState.Card) -> Void) {
            guard var run = designRun, let index = run.cards.firstIndex(where: { $0.id == cardID }) else { return }
            change(&run.cards[index])
            if run.cards[index] != designRun?.cards[index] { designRun = run }
        }

        /// Drops every card's products still to be built; `designRun`'s observer calls it when the run goes.
        func dropCardProducts() {
            cardProductsQueue = []
            cardProductsBuilding = nil
            cardProductsSource = nil
            cardProductsTask?.cancel()
            cardProductsTask = nil
            releaseProductCache()
        }

        /// Drops one card's build, waiting or under way.
        private func dropCardProducts(of cardID: Int) {
            cardProductsQueue.removeAll { $0.cardID == cardID }
            if cardProductsBuilding == cardID {
                cardProductsBuilding = nil
                cardProductsSource = nil
            }
        }

        /// The layout `variant` of the room `slug` changed, or, with none named, the room and so every layout of it:
        /// its card's line goes, since it speaks of the layout as it was, and is built again. Nothing happens when the
        /// layout and the room are still the ones the line was built from, or is being built from, as when the window's
        /// own write comes back through the house's watcher. Quick changes cost one build at a time, since each takes
        /// the last one's place.
        func cardLayoutChanged(room slug: String, variant: String? = nil) {
            guard let run = designRun, run.kind == .design, run.roomSlug == slug else { return }
            // Read once, for the cards without a session.
            lazy var project: (store: ProjectStore, room: Room)? = {
                guard let store = try? house.store(forRoom: slug), let room = try? store.room() else { return nil }
                return (store, room)
            }()
            for card in run.cards {
                guard let saved = card.variant, variant == nil || saved == variant else { continue }
                let known =
                    card.products != nil
                    ? card.productsSource : (cardProductsBuilding == card.id ? cardProductsSource : nil)
                if let known {
                    let current =
                        sessions[StudioModel.key(slug, saved)].map(ProductsSource.init)
                        ?? project.flatMap { project in
                            (try? project.store.layout(variant: saved)).map {
                                ProductsSource(room: project.room, layout: $0)
                            }
                        }
                    if known == current { continue }
                }
                buildCardProductsAgain(card.id, variant: saved)
            }
        }

        /// The installed catalogs or the house's pieces changed, which every line speaks of: each saved card's products
        /// are built again (decision 1234).
        func rebuildCardProducts() {
            guard let run = designRun, run.kind == .design else { return }
            for card in run.cards {
                guard let saved = card.variant,
                    card.products != nil || card.awaitsProducts || cardProductsBuilding == card.id
                else { continue }
                buildCardProductsAgain(card.id, variant: saved)
            }
        }

        private func buildCardProductsAgain(_ cardID: Int, variant: String) {
            changeCard(cardID) {
                $0.awaitsProducts = suggestionStore != nil && ($0.products != nil || $0.awaitsProducts)
                $0.products = nil
            }
            queueCardProducts(cardID, variant: variant)
        }

        /// The layout `variant` was deleted: its card, which the strip shows again, has no products to open.
        func cardLayoutDeleted(room slug: String, variant: String) {
            guard let run = designRun, run.kind == .design, run.roomSlug == slug else { return }
            for card in run.cards where card.variant == variant {
                dropCardProducts(of: card.id)
                changeCard(card.id) {
                    $0.products = nil
                    $0.awaitsProducts = false
                }
            }
        }

        /// Writes `plan`'s summary on the run's card saved as `variant`, if there is one. Products calls it too, each
        /// time its plan lands, so the line follows the layout, its pins and its sizes.
        func showProducts(
            _ plan: ProductPlan, onCardOf variant: String, room slug: String, builtFrom source: ProductsSource
        ) {
            guard suggestionStore?.hasIndex == true, let run = designRun, run.kind == .design, run.roomSlug == slug,
                let card = run.cards.first(where: { $0.variant == variant })
            else { return }
            changeCard(card.id) {
                $0.products = ProductPlanText.summary(plan)
                $0.productsSource = source
                $0.awaitsProducts = false
            }
        }

        /// The design run whose cards' products the strip shows: the selected room's; a critique's cards have none.
        private var productsRun: DesignRunState? {
            guard let run = designRun, run.kind == .design, run.roomSlug == selectedRoom else { return nil }
            return run
        }

        /// The run's card whose products the layout `variant`'s own card carries in the strip, since a saved run card
        /// gives way to its layout's; `nil` with none, and in another room.
        func productsCard(forVariant variant: String) -> DesignRunState.Card? {
            productsRun?.cards.first { $0.variant == variant && $0.products != nil }
        }

        /// Whether a card in the strip carries its products, or did and is having them built again.
        var showsCardProducts: Bool {
            productsRun?.cards.contains { $0.products != nil || $0.awaitsProducts } ?? false
        }

        /// The first layout in the strip whose card carries products or is having them built: where the strip stays
        /// when the run ends, since a run's layouts follow every other and the taller strip would show none (decision
        /// 1235).
        var cardProductsAnchor: StripItem? {
            guard let run = productsRun, suggestionStore?.hasIndex == true else { return nil }
            let building = Set(cardProductsQueue.map(\.cardID) + [cardProductsBuilding].compactMap { $0 })
            let carrying = Set(
                run.cards.filter { $0.products != nil || $0.awaitsProducts || building.contains($0.id) }
                    .compactMap(\.variant))
            return variants.first { carrying.contains($0.id) }.map { .variant($0.id) }
        }

        /// Where the strip scrolls while a run holds it or its cards carry products: when the run ends (decision
        /// 1235); `nil` with nothing to scroll to, and the strip stays where it is (decision 1750).
        var stripRunAnchor: StripItem? { runStripAnchor ?? cardProductsAnchor }

        /// Where the strip scrolls when its number of layouts goes from `old` to `new`: the run, as decision 389 has
        /// it, else, when a layout was added to a strip already filled, the cards that carry their products (decision
        /// 1235); `nil` for the active layout, as when a room is opened and the strip fills from empty.
        func stripAnchor(countFrom old: Int, to new: Int) -> StripItem? {
            runStripAnchor ?? (old > 0 && new > old ? newResultsAnchor ?? cardProductsAnchor : nil)
        }

        /// The first layout of a finished run whose results are the strip's last layouts: where the strip goes when the
        /// run's last layout is listed as the run ends, once `runStripAnchor` has let go (decision 1750).
        private var newResultsAnchor: StripItem? {
            guard let run = designRun, run.isFinished, run.roomSlug == selectedRoom, let last = variants.last else {
                return nil
            }
            let made = Set(run.cards.compactMap(\.variant))
            guard made.contains(last.id) else { return nil }
            return variants.first { made.contains($0.id) }.map { .variant($0.id) }
        }

        /// Whether the strip is taller for the cards' products. During a drag it stays as it was when the drag began,
        /// so the item does not move under the pointer.
        var stripHoldsProducts: Bool { stripHeldProducts ?? showsCardProducts }

        /// A click on a card's products: its room and layout chosen, then Products over it. Nothing changes while
        /// something else holds the window, and Products opens on no other layout when the card's cannot be opened.
        func openCardProducts(_ cardID: Int) {
            guard let run = designRun, let card = run.cards.first(where: { $0.id == cardID }), card.products != nil,
                let variant = card.variant, session == nil || canShowProducts
            else { return }
            if openRoom?.slug != run.roomSlug { selectRoom(run.roomSlug) }
            guard openRoom?.slug == run.roomSlug else { return }
            if activeVariant != variant { selectVariant(variant) }
            // Products already open follows the layout chosen (`productsLayoutChanged`).
            guard activeVariant == variant, mode != .products else { return }
            enterProducts()
        }

        /// Waits until every saved card's products are built or dropped; for tests and screenshots.
        func waitForCardProducts() async {
            while let task = cardProductsTask { await task.value }
        }

        // MARK: Critique

        /// Opens the Critique sheet: the room's layouts, each checked when it is pinned in Compare All, else the active
        /// and the reference when both are valid; invalid ones cannot be checked. The brief is the one
        /// last written here and not yet run (decision 1824), else the room's latest run's.
        func openCritique() {
            guard canCritique, let openRoom else { return }
            let defaults: Set<String> =
                mode == .compareAll
                ? Set(pinnedVariants)
                : Set([activeVariant, referenceVariant].compactMap { $0 })
            let candidates = variants.map { entry in
                CritiqueSheetState.Candidate(
                    variant: entry.id, profileID: entry.profileID, score: entry.plainScore, isValid: entry.isValid,
                    isChecked: entry.isValid && defaults.contains(entry.id))
            }
            var sheet = CritiqueSheetState(
                candidates: candidates,
                brief: critiqueBriefs[openRoom.slug] ?? latestBrief(of: openRoom.slug),
                modelName: modelChoices.first?.name ?? "", considerAppearance: considersAppearance)
            if mode == .edit, sheet.checked.count < 2 {
                // Both must be valid; otherwise the owner checks them.
                for index in sheet.candidates.indices { sheet.candidates[index].isChecked = false }
            }
            critiqueSheet = sheet
            Task { await refreshTally() }
        }

        /// The items locked and naming the same piece in every one of `layouts`, in the first layout's order: the
        /// pieces a critique keeps, whose styles every review is told (decisions 1065 and 1076). An item locked or
        /// naming its piece in only some candidates is left out, so no review is told of a piece its candidate lacks.
        nonisolated static func lockedItems(of layouts: [Layout]) -> [PlacedItem] {
            guard let first = layouts.first else { return [] }
            return first.items.filter { item in
                item.locked && item.pieceID != nil
                    && layouts.allSatisfy { layout in
                        layout.item(item.id).map { $0.locked && $0.pieceID == item.pieceID } ?? false
                    }
            }
        }

        func dismissCritique() {
            keepCritiqueBrief()
            critiqueSheet = nil
        }

        /// The brief of the room's newest run, "" with none.
        private func latestBrief(of slug: String) -> String {
            DesignRunLibrary(house: house).latestBrief(forRoom: slug)?.text ?? ""
        }

        /// Keeps the Critique sheet's brief for the next time it opens over the room, when it was changed from the
        /// latest run's; an unchanged one goes on following the runs (decision 1824).
        private func keepCritiqueBrief() {
            guard let critiqueSheet, let slug = openRoom?.slug, rooms.contains(where: { $0.id == slug }) else { return }
            critiqueBriefs[slug] = critiqueSheet.brief == latestBrief(of: slug) ? nil : critiqueSheet.brief
        }

        /// Starts the critique the sheet describes, closing it.
        func startCritique() async {
            guard !isStoppingToQuit, let sheet = critiqueSheet, sheet.missing(tally: callTally) == nil,
                critiqueBlock(besides: .critique) == nil, let critic, let openRoom
            else { return }
            keepCritiqueBrief()
            critiqueSheet = nil
            rememberConsidersAppearance(sheet.considerAppearance)
            let store = openRoom.store
            let room = openRoom.room
            let playbook = playbook
            let candidates: [CritiqueCandidateInput]
            do {
                candidates = try sheet.checked.map { variant in
                    let layout = try store.layout(variant: variant)
                    return CritiqueCandidateInput(
                        variant: variant, layout: layout, profile: StudioModel.profile(for: layout, in: playbook))
                }
            } catch {
                notice = Notice("A layout could not be read: ", unread: error)
                return
            }
            // The run's record keeps the brief from here.
            critiqueBriefs[openRoom.slug] = nil
            let kept = StudioModel.lockedItems(of: candidates.map(\.layout))
            let call = CritiqueCall(
                room: room,
                brief: DesignBrief(
                    text: sheet.brief, roomType: room.room.roomType, requiredZones: [], requiredKinds: [],
                    keptItems: []),
                candidates: candidates, modelName: sheet.modelName, rounds: sheet.rounds,
                attachPlanImages: sheet.attachPlanImages, playbook: playbook,
                keptPieces: keptPieceNotes(for: kept))
            designRun = DesignRunState(
                kind: .critique, roomSlug: openRoom.slug, modelName: sheet.modelName,
                cards: [.init(id: 0, title: "Critic", stage: .critic(call: 0, ofAtMost: sheet.mostCalls))])
            let library = DesignRunLibrary(house: house)
            let now = designClock
            let timeZone = designTimeZone
            let slug = openRoom.slug
            // The room's own notes for the choice, then each candidate's for its reviews (decision 1265).
            let layouts: [Layout?] = [nil] + candidates.map(\.layout)
            let notes =
                sheet.considerAppearance
                ? Task { await appearanceNotes(room: room.room, layouts: layouts, keptItems: kept) } : nil
            let (events, sink) = AsyncStream.makeStream(of: CritiqueJobEvent.self)
            let job = Task.detached(priority: .userInitiated) {
                var call = call
                if let notes = await notes?.value {
                    call.appearance = notes[0]
                    for index in call.candidates.indices { call.candidates[index].appearance = notes[index + 1] }
                }
                let record = await CritiqueJob.run(
                    call, roomSlug: slug, store: store, library: library, critic: critic, now: now,
                    timeZone: timeZone, progress: { sink.yield($0) })
                sink.finish()
                return record
            }
            runJob = job
            runTask = Task { [weak self] in
                for await event in events {
                    await self?.apply(event)
                }
                let record = await job.value
                self?.designRun?.critique = record.critique
                self?.finishRun()
            }
        }

        private func apply(_ event: CritiqueJobEvent) async {
            func set(_ stage: DesignRunState.Stage, variant: String? = nil) {
                guard var run = designRun, !run.cards.isEmpty else { return }
                run.cards[0].stage = stage
                if let variant { run.cards[0].variant = variant }
                designRun = run
            }
            switch event {
            case .progress(.call(let number, let atMost)): set(.critic(call: number, ofAtMost: atMost))
            case .saved(let variant, _, _):
                set(.chose(variant), variant: variant)
                if let slug = designRun?.roomSlug {
                    await addSavedVariant(variant, room: slug)
                    await addToComparison(variant, room: slug)
                }
            case .choseNothing(let why): set(.choseNothing(why))
            case .canceled: set(.canceled)
            case .recordNotSaved(let words):
                notice = Notice(message: "The critique's record could not be written: \(words)")
            case .finished(let recordID): designRun?.recordID = recordID
            }
        }

        /// The run Compare All's line speaks of: the selected room's while it is under way, and a critique until it is
        /// put away; a designer run's results are columns of the table once it ends (decision 1648).
        var compareRun: DesignRunState? {
            guard mode == .compareAll, let run = designRun, run.roomSlug == selectedRoom,
                !run.isFinished || run.kind == .critique
            else { return nil }
            return run
        }

        /// Whether the run held is a finished critique whose review can be opened now (decision 1645).
        var canShowCritiqueResult: Bool {
            designRun?.hasReview == true && sheetBlock(besides: nil) == nil
        }

        /// Opens the critique's result sheet.
        func showCritiqueResult() {
            guard canShowCritiqueResult else { return }
            showsCritiqueResult = true
        }

        // MARK: Quitting

        /// The question to ask before quitting or closing the window, or `nil` when nothing the app started is under
        /// way (decision 376).
        var quitQuestion: String? {
            if let run = designRun, !run.isFinished {
                return "A designer or critique run is in progress. Stop it and quit?"
            }
            if extractionTask != nil { return "A piece description is being read. Stop it and quit?" }
            if captureTask != nil { return "A capture is being processed into a model. Stop it and quit?" }
            var generating = !previewTasks.isEmpty
            // A retexture from a piece's sheet runs outside the import rows (decision 1494).
            var retexturing = isRetexturingOpenModel
            for row in listingRows {
                switch row.phase {
                case .generating: generating = true
                case .retexturing: retexturing = true
                default: break
                }
            }
            if let paid = PhotoInstructionText.quitLine(
                generating: generating, retexturing: retexturing, editing: isEditingAnyListingPhoto)
            {
                return paid
            }
            if askTask != nil { return "A request to the designer is being read. Stop it and quit?" }
            if !spoken.tasks.isEmpty { return "A change from the Vision Pro is being worked out. Stop it and quit?" }
            if spoken.session?.hasProposals == true {
                return "Changes from the Vision Pro are not kept. Discard them and quit?"
            }
            if !listingTasks.isEmpty || productPreview?.isFinding == true {
                return "A product page is being read. Stop it and quit?"
            }
            // Judge Styles of All Pieces…, or a piece from its sheet or on add (decision 1396).
            if isJudgingStyles { return "Piece styles are being judged. Stop and quit?" }
            return nil
        }

        /// Stops the run and the extraction under way, waits for them (at most `bound`, about the longest a canceled
        /// call takes to end its CLIs), then ends every CLI left (`endChildProcesses`). The app always quits after it,
        /// so from its start no paid generation, edit or retexture starts (`isStoppingToQuit`; decision 1341), and no
        /// subscription call either (decision 1505).
        func stopEverything(bound: Duration = .seconds(12), endChildProcesses: @Sendable () async -> Void) async {
            quitStop = .stopping
            stopRun()
            let run = runTask
            let extraction = extractionTask
            extraction?.cancel()
            let capture = captureTask
            capture?.cancel()
            // A page whose read is stopped here gives its place to none in line.
            let unread = pageReadLine.waiting
            pageReadLine = GenerationLine(limit: GenerationLine<UUID>.pageLimit)
            // Those in line have no task to end them, so they end here as a stopped read does (decision 1484).
            for id in unread {
                let failure = ListingFailure.canceled
                updateListingRow(id) {
                    $0.phase = .failed(hint: ImportRowText.failureHint(failure), reason: failure.description)
                }
            }
            stopAutoSizeReads()
            let changing = Array(spoken.tasks.values)
            for task in changing { task.cancel() }
            stopLookingForHeadset()
            withdrawWaitingEdits()
            // A paid edit is canceled and waited for as a generation is, so its charge is counted (decision 1339).
            // So is a retexture from a piece's sheet, which no import holds (decision 1494).
            let listings =
                Array(listingTasks.values) + listingPromptWork.values.compactMap(\.edit)
                + [retextureTask, previewFindTask].compactMap { $0 } + Array(endingRetextures.values)
                + Array(previewTasks.values)
            for task in listings { task.cancel() }
            let judging = stopStyleJudging()
            let asking = askTask
            asking?.cancel()
            // Whichever comes first: the tasks end, or the bound passes. Not a task group, which would wait for the
            // tasks however long they take (decision 381).
            let (ended, signal) = AsyncStream.makeStream(of: Void.self)
            Task {
                await run?.value
                _ = await extraction?.value
                _ = await capture?.value
                for task in listings { await task.value }
                for task in judging { await task.value }
                for task in changing { await task.value }
                await asking?.value
                signal.yield()
            }
            let deadline = Task {
                try? await Task.sleep(for: bound)
                signal.yield()
            }
            for await _ in ended { break }
            deadline.cancel()
            signal.finish()
            await endChildProcesses()
            await closeSendSession()
        }
    }
#endif
