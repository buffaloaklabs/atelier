#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The designer conversation (decision 1214): the owner's words read by one parse, Core's proposals shown on the plan
    /// in the reference's place, and one kept as one undoable step. A call is made only when a request is sent.
    extension StudioModel {
        /// What the canvas draws beside the edited plan.
        enum CanvasReference: Equatable {
            case variant(String)
            case proposal(EditProposal)
            /// The changes asked for in the headset and not kept (decision 2113).
            case changes
        }

        /// Where a proposal stands.
        enum ProposalState: Equatable {
            /// It can be shown and kept.
            case open
            /// The layout or the room is no longer the one it was made from.
            case stale
            /// It was made for a layout not open now, named "living-rect / good".
            case elsewhere(String)
            case kept
            /// It was kept, and its step was undone since; a redo makes it `kept` again (decision 2084).
            case undone
            case discarded
            /// Its product's import was started; the words that say what comes next.
            case importing(String)
            /// Its layout, or its room, was deleted.
            case layoutDeleted
        }

        /// Whether the window has the pane: only with a parser.
        var showsConversation: Bool { editParser != nil }

        /// Whether a request may be sent.
        var canAsk: Bool { askBlock == nil }

        /// Why a request may not be sent now, for the field's help; `nil` when one may.
        var askBlock: String? {
            if editParser == nil { return "No models are connected." }
            if conversation.isBusy { return "Wait for the answer, or cancel the request." }
            if let run = designRun, !run.isFinished { return "A run is under way; stop it or wait for it to end." }
            if session == nil { return "Open a layout first." }
            return conversationHold
        }

        /// What else holds the window, from a request and from Keep alike: another mode, a sheet, a drag.
        private var conversationHold: String? {
            switch mode {
            case .edit: break
            case .compareAll: return "Leave Compare All first."
            case .importing: return "Leave the import first."
            case .products: return "Leave Products first."
            }
            if let block = sheetBlock(besides: nil) { return block }
            return isPresentingSheet || editsAreOff ? "Close the open sheet first." : nil
        }

        /// What stands beside the edited plan: the proposal shown, else the reference variant.
        var canvasReference: CanvasReference? {
            if let shownProposal { return .proposal(shownProposal) }
            if !unkeptChanges.isEmpty { return .changes }
            return referenceVariant.map(CanvasReference.variant)
        }

        /// Designer > Ask the Designer: puts the cursor in the request's field.
        func focusRequest() {
            guard canAsk else { return }
            requestFocusCount += 1
        }

        // MARK: Asking

        /// Why the words in the field are too long to send, for the line under it; `nil` when they are not, and for an
        /// empty field, which says enough by itself.
        var requestProblem: String? {
            guard !requestDraft.allSatisfy(\.isWhitespace) else { return nil }
            return Conversation.refusalBeforeCall(requestDraft)
        }

        /// Whether Send is on: a request may be sent, and the field holds one.
        var canSendRequest: Bool { canAsk && Conversation.refusalBeforeCall(requestDraft) == nil }

        /// Sends the words in the field; they stay there when nothing could be read. Does nothing while Send is off, so
        /// Return cannot clear an over-long request or add an empty turn.
        func sendRequest() {
            guard canSendRequest else { return }
            ask(requestDraft)
        }

        /// Reads `words` about the layout open now and resolves them into proposals, off the main actor, after the edits
        /// queued before it have landed. Nothing when `canAsk` is false.
        func ask(_ words: String) {
            // Once a quit has begun no model call starts (decision 1505).
            guard !isStoppingToQuit, canAsk, let parser = editParser, let target = activeTarget, conversation.begin()
            else { return }
            let selected = selectedItemID
            let chosen = editParserSetting.chosenModel(among: parser.choices)
            // The field is off while the request is read, so it gives up the focus it is given back in `receive`.
            requestHadFocus = requestFieldHasFocus
            askingWords = words
            askTask = Task.detached(priority: .userInitiated) { [weak self] in
                await self?.waitForQueuedCommits()
                guard var basis = await self?.requestBasis(target, words: words, selectedItemID: selected) else {
                    let reason = Task.isCancelled ? ConversationText.canceled : ConversationText.layoutClosed
                    await self?.receive(
                        ConversationTurn(words: words, answer: .failed(reason), modelName: nil), for: target, room: nil)
                    return
                }
                if let reading = basis.suggestions {
                    basis.context.suggestions = reading.read()
                    basis.context.suggestionsUnreadable = basis.context.suggestions == nil
                }
                let turn = await ConversationJob.run(
                    words: words, parser: parser, chosen: chosen, request: basis.request, context: basis.context,
                    seed: { [weak self] scope in await self?.nextSeed(for: scope) ?? 1 },
                    shouldStop: { Task.isCancelled })
                await self?.receive(turn, for: target, room: basis.context.room.room)
            }
        }

        /// Ends the request being read, its model call included; its turn says it was canceled.
        func cancelAsking() {
            askTask?.cancel()
        }

        /// Waits until no request is being read, for tests and screenshots.
        func waitForAsking() async {
            await askTask?.value
        }

        /// What a request takes from the window.
        private struct RequestBasis: Sendable {
            var request: EditParseRequest
            var context: EditResolverContext
            var suggestions: SuggestionReading?
        }

        /// The index as Suggest… reads it, read off the main actor.
        struct SuggestionReading: Sendable {
            var store: SuggestionStore
            var profileID: String?
            var items: [String: SuggestionItemKey]

            /// `nil` when the index cannot be read, so a swap offers the house's pieces alone and says so.
            func read() -> SuggestionSnapshot? {
                do throws(SuggestionStoreError) {
                    var budgets: [String: Money] = [:]
                    for (id, key) in items { budgets[id] = try store.budget(for: key) }
                    var snapshot = SuggestionSnapshot(
                        products: SuggestionSources.showable(
                            try store.products(), registry: SourceRegistry.loadInstalled(store: store), now: Date()),
                        judgments: try store.judgments(), pageSizes: store.pageSizesForMatching().sizes,
                        dismissed: try store.dismissed(profileID: profileID), budget: nil)
                    snapshot.itemBudgets = budgets
                    return snapshot
                } catch {
                    return nil
                }
            }
        }

        func suggestionReading(for target: CommitTarget, layout: Layout) -> SuggestionReading? {
            suggestionStore.map { store in
                SuggestionReading(
                    store: store, profileID: productsProfile(for: layout)?.id,
                    items: Dictionary(
                        layout.items.map { item in
                            let of = SuggestionTarget(
                                roomSlug: target.room, variant: target.variant, itemID: item.id)
                            return (item.id, suggestionItemKey(of))
                        }, uniquingKeysWith: { first, _ in first }))
            }
        }

        private func requestBasis(
            _ target: CommitTarget, words: String, selectedItemID: String?
        ) -> RequestBasis? {
            guard let session = sessions[StudioModel.key(target.room, target.variant)] else { return nil }
            let layout = session.layout
            let profiles = StudioModel.profiles(in: playbook)
            let suggestions = suggestionReading(for: target, layout: layout)
            var context = EditResolverContext(
                room: session.room, layout: layout, report: session.report, roomSlug: target.room,
                variant: target.variant, profile: profile(for: layout), profiles: profiles, pieces: pieces,
                now: designClock(), words: words)
            context.tastePieces = tastePieces
            return RequestBasis(
                request: EditParseRequest(
                    room: session.room, layout: layout, selectedItemID: selectedItemID, profiles: profiles,
                    housePieces: pieces, turns: recentTurns(about: target), words: words),
                context: context,
                suggestions: suggestions)
        }

        /// The turns a request about `target` carries: those asked about it, since another layout's or room's name items
        /// it may lack (decision 1650).
        private func recentTurns(about target: CommitTarget) -> [ConversationTurn] {
            let targets = conversationTargets
            return conversation.recentTurns { targets[$0.id] == target }
        }

        private func nextSeed(for scope: AlternativeScope) -> UInt64 {
            conversation.seed(for: scope)
        }

        /// Adds the turn and shows its first proposal, unless its layout is no longer the one open or a drag is under
        /// way, whose plan would change size under the pointer.
        private func receive(_ turn: ConversationTurn, for target: CommitTarget, room: Room?) {
            conversation.finish(turn)
            conversationTargets[turn.id] = target
            conversationRooms[turn.id] = room
            showsTranscript = true
            // A request that was not read stays in the field, to send again.
            let isRead = if case .failed = turn.answer { false } else { true }
            if isRead, requestDraft == askingWords { requestDraft = "" }
            askingWords = nil
            askTask = nil
            if case .proposals(let proposals) = turn.answer, let first = proposals.first, !isDragging { show(first) }
            // Not while the owner types in another field.
            if requestHadFocus, !isEditingText { focusRequest() }
            requestHadFocus = false
        }

        /// `--ask` and `--keep-proposal` (decision 1218): asks each request in order, waiting for its answer, then keeps
        /// the last answer's proposal `number`, counted from 1. The notice says why one was not asked or kept.
        func askAtLaunch(_ requests: [String], keeping number: Int?) async {
            for words in requests {
                if let askBlock {
                    notice = Notice(message: "The request could not be asked. \(askBlock)")
                    return
                }
                ask(words)
                await waitForAsking()
            }
            guard let number else { return }
            guard case .proposals(let proposals)? = conversation.turns.last?.answer,
                proposals.indices.contains(number - 1)
            else {
                notice = Notice(message: "The last answer has no proposal \(number) to keep.")
                return
            }
            await keep(proposals[number - 1])
            await waitForPlacements()
        }

        // MARK: Proposals

        private func turn(of proposal: EditProposal) -> ConversationTurn? {
            conversation.turns.last { turn in
                guard case .proposals(let proposals) = turn.answer else { return false }
                return proposals.contains { $0.id == proposal.id }
            }
        }

        func proposalState(_ proposal: EditProposal) -> ProposalState {
            if let settled = settledProposals[proposal.id] { return settled }
            guard let turn = turn(of: proposal), let target = conversationTargets[turn.id] else { return .stale }
            guard target == activeTarget, let session else {
                return .elsewhere("\(target.room) / \(layoutName(target.variant, inRoom: target.room))")
            }
            return session.layout == proposal.baseLayout && session.room.room == conversationRooms[turn.id]
                ? .open : .stale
        }

        /// Whether Keep is on for `proposal`: it is open and nothing else holds the window.
        func canKeep(_ proposal: EditProposal) -> Bool {
            proposalState(proposal) == .open && conversationHold == nil
        }

        /// Draws `proposal` in the reference's place, over the plan rather than the 3D view.
        func show(_ proposal: EditProposal) {
            guard mode == .edit, proposalState(proposal) == .open else { return }
            hideRoom3D()
            shownProposal = proposal
        }

        /// Puts the reference variant back in place of `proposal`, which stays open.
        func hide(_ proposal: EditProposal) {
            if shownProposal?.id == proposal.id { shownProposal = nil }
        }

        /// Gives the reference its place back when the layout or the room the proposal shown was made from has changed;
        /// the proposal's card says it is out of date.
        func hideStaleProposal() {
            if let shownProposal, proposalState(shownProposal) == .stale { self.shownProposal = nil }
        }

        /// Whether the product `id` is still in the index and may still be shown, read from disk off the main actor as a
        /// request reads it.
        private func isStillSuggested(_ id: String) async -> Bool {
            guard let store = suggestionStore else { return false }
            return await Task.detached(priority: .userInitiated) {
                guard let products = try? store.products() else { return false }
                return SuggestionSources.showable(
                    products.filter { $0.id == id }, registry: SourceRegistry.loadInstalled(store: store), now: Date()
                ).isEmpty == false
            }.value
        }

        /// Applies `proposal` as one undoable step that carries the request, once the edits queued before it have landed;
        /// an index product's import is started instead. Writes nothing when the layout or the room has
        /// changed since, when the step is refused or leaves the layout invalid, or when the product has left the index,
        /// and says which.
        func keep(_ proposal: EditProposal) async {
            await waitForQueuedCommits()
            guard conversationHold == nil, let turn = turn(of: proposal), let target = conversationTargets[turn.id]
            else { return }
            switch proposalState(proposal) {
            case .open: break
            case .stale:
                notice = Notice(message: ConversationText.stale)
                return
            default: return
            }
            switch proposal.action {
            case .importSuggestion(let productID, let item):
                guard let candidate = proposal.suggestion else { return }
                guard await isStillSuggested(productID) else {
                    notice = Notice(message: ConversationText.noLongerSuggested(candidate.product.name))
                    return
                }
                // The window went on while the index was read.
                guard conversationHold == nil else { return }
                switch proposalState(proposal) {
                case .open: break
                case .stale:
                    notice = Notice(message: ConversationText.stale)
                    return
                default: return
                }
                guard
                    importSuggestion(
                        candidate: candidate, target: item, now: Date(),
                        thumbnail: suggestionThumbnail(for: candidate.product))
                else { return }
                settle(
                    proposal,
                    as: .importing(ConversationText.importing(candidate.product.name, itemID: item.itemID)))
            case .apply(let operations):
                let room = conversationRooms[turn.id]
                let request = EditRequestRecord(words: turn.words, requested: proposal.requested)
                let outcome = await commit(to: target, source: .other) { session throws(EditSessionError) in
                    // Read again here, where no other edit can land between the check and the step.
                    guard session.layout == proposal.baseLayout, session.room.room == room else { return nil }
                    return try session.apply(
                        operations, named: proposal.stepName, request: request, proposalID: proposal.id)
                }
                switch outcome {
                case .applied:
                    settle(proposal, as: .kept)
                    refreshPlacements(ofRoom: target.room)
                case .refused(let refused):
                    guard let session = sessions[StudioModel.key(target.room, target.variant)],
                        operations.indices.contains(refused.index)
                    else { return }
                    notice = Notice(
                        message: ConversationText.notKept(
                            ConversationText.refusal(
                                refused, of: operations[refused.index], in: session.layout, room: session.room)))
                case .invalid(let issues):
                    notice = Notice(message: ConversationText.notKept(ConversationText.invalid(issues)))
                case nil:
                    if proposalState(proposal) == .stale { notice = Notice(message: ConversationText.stale) }
                }
            }
        }

        /// Whether products can be looked for in the place of the plain item `proposal` adds: it can be kept, or was kept
        /// and the item is still a plain one of the layout open (decision 1890).
        func canFindProducts(for proposal: EditProposal) -> Bool {
            // `canSuggest` asks for a selected item, which this one is only once it is kept.
            guard let itemID = proposal.plainAddedItemID, suggestionStore != nil, canChangeStyle,
                conversationHold == nil
            else { return false }
            switch proposalState(proposal) {
            case .open: return proposal.isValid
            case .kept:
                guard let turn = turn(of: proposal), conversationTargets[turn.id] == activeTarget,
                    let item = session?.layout.item(itemID)
                else { return false }
                return item.pieceID == nil && !item.locked
            default: return false
            }
        }

        /// Keeps `proposal` when it is not kept yet, selects the item it added and opens Suggest… on it.
        func findProducts(for proposal: EditProposal) async {
            guard canFindProducts(for: proposal), let itemID = proposal.plainAddedItemID else { return }
            if proposalState(proposal) == .open { await keep(proposal) }
            guard proposalState(proposal) == .kept, canFindProducts(for: proposal) else { return }
            selectedItemID = itemID
            openSuggestions()
        }

        /// Puts `proposal` aside, and the reference variant back when it was the one shown.
        func discard(_ proposal: EditProposal) {
            guard settledProposals[proposal.id] == nil else { return }
            settle(proposal, as: .discarded)
        }

        /// The layout `variant` of the room `slug` was deleted, or, with none named, the room: its open proposals say so,
        /// since they can no longer be shown or kept (decision 1651).
        func settleProposals(ofRoom slug: String, variant: String? = nil) {
            for turn in conversation.turns {
                guard let target = conversationTargets[turn.id], target.room == slug,
                    variant == nil || target.variant == variant, case .proposals(let proposals) = turn.answer
                else { continue }
                for proposal in proposals where settledProposals[proposal.id] == nil {
                    settle(proposal, as: .layoutDeleted)
                }
            }
        }

        /// Settles the proposals of each layout the room `slug` no longer lists, which another Mac deleted; none when the
        /// room's manifest cannot be read.
        func settleProposalsOfDeletedLayouts(inRoom slug: String) {
            let asked = Set(conversationTargets.values.filter { $0.room == slug }.map(\.variant))
            guard !asked.isEmpty, let names = try? house.store(forRoom: slug).manifest().variants.map(\.name) else {
                return
            }
            for gone in asked where !names.contains(gone) { settleProposals(ofRoom: slug, variant: gone) }
        }

        private func settle(_ proposal: EditProposal, as state: ProposalState) {
            settledProposals[proposal.id] = state
            hide(proposal)
        }

        /// What an import's card and the inspector say of its product: Suggest…'s own words.
        struct ImportFacts: Equatable {
            var price: String
            var size: String
            /// The credit its source's terms require near the product (decision 951).
            var credits: [String]
        }

        /// The facts of the product `proposal` would import; `nil` for a proposal that imports nothing.
        func importFacts(of proposal: EditProposal) -> ImportFacts? {
            guard let candidate = proposal.suggestion else { return nil }
            _ = sourceRegistryVersion
            let registry = sourceRegistry()
            let now = Date()
            return ImportFacts(
                price: SuggestionText.price(candidate.product, now: now, registry: registry),
                size: SuggestionText.size(candidate),
                credits: SuggestionAttribution.credits(
                    for: candidate.product, registry: registry))
        }

        /// The thumbnail Suggest… would show for `product`, for its row once saved (decision 1032).
        private func suggestionThumbnail(for product: SuggestionProduct) -> SuggestionThumbnailRequest? {
            guard let store = suggestionStore else { return nil }
            return SuggestionThumbnailPolicy.requests(
                for: [product], registry: sourceRegistry(), now: Date(),
                hosts: SuggestionThumbnailHostLookup(
                    plugins: PluginStore(dataDirectory: store.root.deletingLastPathComponent())),
                scripted: thumbnailBinding?.scripted ?? false)[product.id]
        }
    }
#endif
