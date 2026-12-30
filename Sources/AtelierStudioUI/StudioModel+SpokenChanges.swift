#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import ImageIO
    import Synchronization
    import UniformTypeIdentifiers

    /// Changes to a piece asked for in the headset (decision 2113): each request worked out by a `PieceChanger`, shown
    /// in the room as a proposal, and written to the house only on Keep. The open changes are this window's, so a
    /// connection that drops and comes back finds them.
    extension StudioModel {
        /// What the window holds of the changes.
        struct SpokenChanges {
            /// What the owner was asked in the headset.
            enum Ask {
                case money(PieceChangeOffer)
                case photo(PieceChangeOffer)
            }

            /// The change kept last, which the headset may still undo while nothing came after it.
            struct Kept {
                var id: UUID
                var itemIDs: [String]
                var layout: Layout
                /// How many steps the layout could undo just after.
                var undoCount: Int
            }

            var session: ChangeSession?
            /// The room with the changes in it, worked out from `basis`; nil when nothing is shown.
            var composed: ChangeSession.Composed?
            var basis: Layout?
            /// The room `composed` was worked out in.
            var basisRoom: Room?
            var report: RuleReport?
            /// What was last said of each change, said again to a headset that comes back.
            var states: [UUID: ChangeState] = [:]
            var asks: [UUID: Ask] = [:]
            var tasks: [UUID: Task<Void, Never>] = [:]
            /// Bumped with each run of a change, so an older run's end is not taken for the newer one's.
            var runs: [UUID: Int] = [:]
            var folder: URL?
            var refresh: Task<Void, Never>?
            var kept: Kept?
            var isKeeping = false
            /// The Keep asked for last, which the next waits for.
            var keeping: Task<Void, Never>?
            /// The Keeps asked for and not finished, by a number each.
            var keepsUnderWay: Set<UUID> = []
            /// What the headset said meanwhile, in order, each with the layout it was shown.
            var held: [(said: HeadsetChange, target: CommitTarget)] = []
            /// A connection being made takes the lost headset's search over, and gives it back if it fails.
            var resumes: AnchoredSessionInfo?
            var endingSearch: Task<Void, Never>?
            /// The pieces of the changes over, so that a late action on one is answered.
            var over: [UUID: [String]] = [:]
            /// How many times the headset was found again with nothing sent to it since.
            var fruitlessReturns = 0
            /// What the headset was last told of the thumbs.
            var saidThumbs: PieceThumbs?
            struct ShownProduct {
                var piece: Piece
                var productID: String
            }
            /// Every product the changes have shown, by its piece's ID.
            var shownProducts: [String: ShownProduct] = [:]
            /// The headset looked for since its connection dropped, and the task looking.
            var lost: AnchoredSessionInfo?
            var search: Task<Void, Never>?
            /// Keeps the Mac awake while a headset may ask for changes.
            var awake: (any NSObjectProtocol)?
        }

        /// The room with the changes in it, for the plan beside the edited one; nil when none is to be kept there.
        var spokenScene: PlanScene? {
            guard !unkeptChanges.isEmpty, let composed = spoken.composed, let report = spoken.report, let session
            else { return nil }
            if let cached = spokenSceneCache, cached.layout == composed.layout, cached.report == report,
                cached.scene.textScale == canvasTextScale.current, cached.drawing == pieceDrawing
            {
                return cached.scene
            }
            var options = canvasPlanOptions
            for piece in composed.pieces { options.pieceNames[piece.id] = piece.name }
            let scene = PlanSceneBuilder.build(
                room: session.room.room, layout: composed.layout, report: report, options: options)
            spokenSceneCache = CachedScene(
                layout: composed.layout, report: report, scene: scene, drawing: pieceDrawing)
            return scene
        }

        static let usualAllowanceKey = "SpokenChangesUsualCents"

        /// Whether this Mac can make changes asked for in a headset: it can read words, has catalogs to look in, and
        /// can get a product's model.
        var takesSpokenChanges: Bool {
            listingServices != nil && editParser != nil && suggestionStore != nil && !isStoppingToQuit
        }

        private var spokenTarget: CommitTarget? {
            spoken.session.map { CommitTarget(room: $0.roomSlug, variant: $0.variant) }
        }

        var spokenLayoutSession: EditSession? {
            spokenTarget.flatMap { sessions[StudioModel.key($0.room, $0.variant)] }
        }

        /// The changes shown in the headset and not kept, when their layout is the one open.
        var unkeptChanges: [ChangeSession.Change] {
            guard spokenTarget == activeTarget else { return [] }
            return spoken.session?.changes.filter(\.trail.canUndo) ?? []
        }

        // MARK: What the headset says

        func heardFromHeadset(_ said: HeadsetChange) {
            guard let info = anchoredSession, takesSpokenChanges else { return }
            // A thumb is about the piece shown as it is given, and waits for no Keep.
            if case .thumb(let thumb) = said { return takeThumb(thumb) }
            let target = CommitTarget(room: info.roomSlug, variant: info.variant)
            if holds(said) {
                spoken.held.append((said, target))
            } else {
                takeNow(said, shown: target)
            }
        }

        /// Whether `said` waits for a Keep under way, whose change goes on under its own ID until it is written, behind
        /// whatever waits already. Stopping a change that is being worked out never waits.
        private func holds(_ said: HeadsetChange) -> Bool {
            guard !spoken.keepsUnderWay.isEmpty || !spoken.held.isEmpty else { return false }
            guard case .action(let action) = said, let id = action.changeID else { return true }
            return !(action.kind == .cancel && spoken.session?.change(id) != nil)
        }

        private func takeHeld() {
            while spoken.keepsUnderWay.isEmpty, !spoken.held.isEmpty {
                let (said, target) = spoken.held.removeFirst()
                if case .request(let request) = said {
                    guard let info = anchoredSession,
                        target == CommitTarget(room: info.roomSlug, variant: info.variant)
                    else {
                        // Another layout is shown there by now.
                        sayChange(request.id, request.itemIDs, .ended, ChangeText.over)
                        continue
                    }
                }
                takeNow(said, shown: target)
            }
        }

        private func takeNow(_ said: HeadsetChange, shown target: CommitTarget) {
            if case .action(let action) = said {
                // What is not kept stays, and this window offers to keep or discard it.
                if action.kind == .finish { return }
                // An action on a change is about the layout it was asked for, whichever is shown now.
                if action.changeID != nil { return take(action) }
            }
            openChangeSession(target)
            switch said {
            case .request(let request): takeRequest(request)
            case .action(let action): take(action)
            case .thumb: break
            }
        }

        /// `--say-change`: asks for each change as a headset would, waiting for one to be worked out before the next
        /// (decision 2116).
        func sayAtLaunch(_ changes: [StudioLaunchOptions.SaidChange]) async {
            for change in changes {
                guard anchoredSession != nil, let layout = session?.layout, layout.item(change.itemID) != nil else {
                    notice = Notice(message: "The change of \(change.itemID) could not be asked for.")
                    return
                }
                let id = UUID()
                heardFromHeadset(
                    .request(
                        ChangeRequest(
                            id: id, sendID: UUID(), itemIDs: layout.matchingSet(of: change.itemID),
                            words: change.words)))
                await spoken.tasks[id]?.value
                if let state = spoken.states[id], state.phase != .shown { notice = Notice(message: state.line) }
            }
        }

        private func openChangeSession(_ target: CommitTarget) {
            if spokenTarget == target { return stayAwake() }
            // The allowance is the connection's, whichever of the room's layouts is shown.
            let allowance = spoken.session?.allowance
            // What waited behind a Keep is still to be answered.
            let held = spoken.held
            if spoken.session?.hasProposals == true { notice = Notice(message: ChangeText.leftBehind) }
            endSpokenChanges()
            var session = ChangeSession(roomSlug: target.room, variant: target.variant)
            if let allowance { session.allowance = allowance }
            spoken.held = held
            spoken.session = session
            spoken.folder = Self.newListingFolder()
            stayAwake()
        }

        private func stayAwake() {
            guard spoken.awake == nil else { return }
            spoken.awake = ProcessInfo.processInfo.beginActivity(
                options: .idleSystemSleepDisabled, reason: "A Vision Pro may ask for changes to the room")
        }

        private func takeRequest(_ request: ChangeRequest) {
            // The headset names the piece pinched first.
            let itemIDs = ChangeText.onlyOne(request.words) ? Array(request.itemIDs.prefix(1)) : request.itemIDs
            // The change of these items asked for again goes on under the new ID.
            for change in spoken.session?.changes ?? []
            where !Set(change.itemIDs).isDisjoint(with: itemIDs) && change.id != request.id {
                stopRun(of: change.id)
                spoken.states[change.id] = nil
                spoken.asks[change.id] = nil
            }
            // "Another one" of a change undone in the headset, which holds it no longer, is of what was asked before.
            let asked = spoken.session?.changes.first { Set($0.itemIDs) == Set(itemIDs) && !$0.seen.isEmpty }
            let earlier = SpokenPhrases.action(in: request.words) == .another ? asked?.words : nil
            let replaced = spoken.session?.begin(request.id, itemIDs: itemIDs, words: earlier ?? request.words) ?? []
            for change in replaced { sayChange(change.id, change.itemIDs, .ended, ChangeText.replaced) }
            // What they showed goes, whatever comes of the new one.
            if replaced.contains(where: \.trail.canUndo) { Task { await refreshSpokenChanges() } }
            runChange(request.id, another: earlier != nil)
        }

        private func take(_ action: ChangeAction) {
            switch action.kind {
            case .begin:
                Task { await sayTerms() }
                for state in spoken.states.values { say(state) }
                sayThumbs(always: true)
                return
            case .finish: return
            case .allow:
                allow(action.cents ?? 0)
                return
            default: break
            }
            guard let id = action.changeID else { return }
            if action.kind == .undo, spoken.session?.change(id) == nil {
                Task { await undoKept(id) }
                return
            }
            guard let change = spoken.session?.change(id) else {
                if let itemIDs = spoken.over[id] { sayChange(id, itemIDs, .ended, ChangeText.over) }
                return
            }
            switch action.kind {
            case .keep: startKeeping([id])
            case .undo: stepBack(id) { $0.undo() }
            case .restore: stepBack(id) { $0.restore() }
            case .another: runChange(id, another: true)
            case .turn: Task { await turnChange(id) }
            case .cancel:
                stopRun(of: id)
                spoken.asks[id] = nil
                sayWhereItStands(id, line: ChangeText.stopped)
            case .choose:
                guard let ask = spoken.asks[id], let choice = action.choice else { return }
                answer(ask, choice, change)
            case .begin, .finish, .allow: break
            }
        }

        /// Takes `cents` more for models; false when it is no amount that was offered.
        @discardableResult
        private func allow(_ cents: Int) -> Bool {
            guard spoken.session?.allowance.allow(cents) == true else { return false }
            settings.set(cents, forKey: Self.usualAllowanceKey)
            Task { await sayTerms() }
            return true
        }

        private func sayTerms() async {
            guard let generator = listingServices?.generator, let spending = listingServices?.spending,
                let cap = try? await spending.cap(), let spent = try? await spending.monthToDate(),
                let price = ChangeAllowance.cents(generator.estimate(GenerationOptions()))
            else {
                // No paid models here: free ones are all there is to offer.
                await anchoredViewerIfMade?.say(
                    .terms(
                        ChangeTerms(
                            modelCents: 0, offers: [0], usual: 0, left: spoken.session?.allowance.left, monthLeft: 0)))
                return
            }
            let left = max(0, cap.amount - spent.amount)
            let monthLeft = ChangeAllowance.cents(Money(amount: left, currency: "USD")) ?? 0
            let usual = settings.object(forKey: Self.usualAllowanceKey) as? Int
            await anchoredViewerIfMade?.say(
                .terms(
                    ChangeTerms(
                        modelCents: price, offers: ChangeAllowance.offers,
                        usual: usual.flatMap { ChangeAllowance.offers.contains($0) ? $0 : nil },
                        left: spoken.session?.allowance.left.map { min($0, ChangeTerms.maximumCents) },
                        monthLeft: monthLeft)))
        }

        // MARK: Working one out

        private func isCurrent(_ id: UUID, run: Int) -> Bool {
            spoken.runs[id] == run && spoken.session?.change(id) != nil
        }

        /// Ends the run of change `id`. A model it is paying for is finished and saved all the same.
        private func stopRun(of id: UUID) {
            spoken.tasks.removeValue(forKey: id)?.cancel()
            spoken.runs[id, default: 0] += 1
        }

        private func beginRun(_ id: UUID, _ work: @escaping @MainActor (StudioModel, Int) async -> Void) {
            stopRun(of: id)
            spoken.asks[id] = nil
            let run = spoken.runs[id, default: 0]
            let pause = spokenRepeat
            spoken.tasks[id] = Task { [weak self] in
                // A model takes minutes, and the headset gives up a Mac it hears nothing from.
                let repeater = Task { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: pause)
                        guard let self, !Task.isCancelled else { return }
                        self.repeatWorking(id)
                    }
                }
                defer { repeater.cancel() }
                guard let self else { return }
                await work(self, run)
                if self.spoken.runs[id] == run { self.spoken.tasks[id] = nil }
            }
        }

        /// Works change `id` out from its words. `another` starts from the piece as it was before this change, and
        /// passes over what was shown; `freeOnly` pays for nothing.
        private func runChange(_ id: UUID, another: Bool = false, freeOnly: Bool = false) {
            guard let change = spoken.session?.change(id), let services = listingServices, let parser = editParser
            else { return }
            sayChange(id, change.itemIDs, .working, ChangeText.line(.reading))
            beginRun(id) { studio, run in
                await studio.waitForQueuedCommits()
                guard let input = await studio.changeInput(id, another: another, freeOnly: freeOnly) else {
                    if studio.isCurrent(id, run: run) {
                        studio.sayWhereItStands(id, line: ChangeText.gone, failed: true)
                    }
                    return
                }
                guard let changer = studio.pieceChanger(services, parser) else { return }
                let outcome = await changer.change(input) { [weak studio] step in
                    await studio?.changeStep(step, of: id, run: run)
                }
                await studio.changeEnded(outcome, id, run: run)
            }
        }

        private func changeStep(_ step: PieceChangeStep, of id: UUID, run: Int) {
            guard isCurrent(id, run: run), let change = spoken.session?.change(id) else { return }
            sayChange(id, change.itemIDs, .working, ChangeText.line(step))
        }

        private func pieceChanger(_ services: ListingServices, _ parser: any EditParsing) -> PieceChanger? {
            guard let folder = spoken.folder else { return nil }
            let robots = sizeReadRobots
            let transport = services.transport
            return PieceChanger(
                parser: parser, matcher: lookMatcher, finder: productLookFinder(services),
                maker: SpokenModelMaker(studio: self),
                mayReadLaterPage: { await robots.verdict(for: $0, transport: transport) == .allowed }, folder: folder)
        }

        /// What change `id` is worked out from, read off the main actor: the room with the changes shown, or without
        /// this one for another.
        private func changeInput(_ id: UUID, another: Bool, freeOnly: Bool) async -> PieceChangeInput? {
            guard let changes = spoken.session, let change = changes.change(id), let target = spokenTarget,
                let session = spokenLayoutSession
            else { return nil }
            let layout = session.layout
            let room = session.room
            let profile = profile(for: layout)
            let profiles = StudioModel.profiles(in: playbook)
            let housePieces = pieces
            let tastePieces = tastePieces
            let reading = suggestionReading(for: target, layout: layout)
            let now = designClock()
            let store = suggestionStore
            let used = another ? Set(changes.changes.map(\.id)).subtracting([id]) : nil
            let (context, photos) = await Task.detached(priority: .userInitiated) {
                let composed = changes.composed(on: layout, room: room, profile: profile, only: used)
                var context = EditResolverContext(
                    room: room, layout: composed.layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: composed.layout, profile: profile),
                    roomSlug: target.room, variant: target.variant, profile: profile, profiles: profiles,
                    pieces: housePieces + composed.pieces, now: now, words: change.words)
                context.suggestions = reading?.read()
                context.tastePieces = tastePieces
                return (context, store?.photoFiles() ?? [:])
            }.value
            guard let first = context.layout.item(change.itemIDs[0]) else { return nil }
            let name = context.pieces.first { $0.id == first.pieceID }?.name ?? "A plain piece"
            let allowed = changes.allowance.allowed ?? 0
            return PieceChangeInput(
                words: change.words, itemIDs: change.itemIDs, context: context, shown: another ? change.seen : [],
                currentName: name, chosenModel: editParserSetting.chosenModel(among: editParser?.choices ?? []),
                freeOnly: freeOnly || allowed == 0, photos: photos)
        }

        private func changeEnded(_ outcome: PieceChangeOutcome, _ id: UUID, run: Int) async {
            guard isCurrent(id, run: run), let change = spoken.session?.change(id) else { return }
            switch outcome {
            case .shown(let piece): await showResult(.product(piece), in: id, run: run)
            case .edited(let proposal):
                guard case .apply(let operations) = proposal.action else {
                    return sayWhereItStands(id, line: ChangeText.onlyThisPiece, failed: true)
                }
                await showResult(.edit(operations, title: proposal.title), in: id, run: run)
            case .asksPhoto(let offer):
                spoken.asks[id] = .photo(offer)
                let photos = offer.offer.photos.prefix(ChangeText.maximumPhotos)
                let pictures = await Task.detached { photos.map { ChangeThumbnail.jpeg(of: $0) } }.value
                guard isCurrent(id, run: run), spoken.asks[id] != nil else { return }
                sayChange(
                    id, change.itemIDs, .asking, ChangeText.whichPhoto(offer.item.name),
                    choices: ChangeText.photoChoices(pictures))
            case .asksMoney(let offer):
                spoken.asks[id] = .money(offer)
                sayChange(
                    id, change.itemIDs, .asking,
                    ChangeText.costs(offer.item.name, offer.offer.price, left: spoken.session?.allowance.left ?? 0),
                    choices: ChangeText.moneyChoices(for: offer.offer.price))
            case .question(let words), .nothing(let words): sayWhereItStands(id, line: words, failed: true)
            case .waits(let productID, let words):
                // Another may be asked for in its place.
                spoken.session?.update(id) { $0.seen.insert(productID) }
                sayWhereItStands(id, line: words, failed: true)
            case .canceled: sayWhereItStands(id, line: ChangeText.stopped)
            }
        }

        private func showResult(_ result: ChangeSession.Result, in id: UUID, run: Int) async {
            spoken.session?.show(result, in: id)
            await refreshSpokenChanges()
            // The headset has the piece before it is told so.
            await waitForAnchoredSends()
            guard isCurrent(id, run: run) else { return }
            sayWhereItStands(id)
        }

        private func answer(_ ask: SpokenChanges.Ask, _ choice: Int, _ change: ChangeSession.Change) {
            let id = change.id
            switch (ask, choice) {
            case (_, ChangeText.leaveChoice):
                spoken.asks[id] = nil
                sayWhereItStands(id, line: ChangeText.stopped)
            case (.money, ChangeText.freeChoice): runChange(id, freeOnly: true)
            case (.money(let offer), let cents):
                guard ChangeText.moneyChoices(for: offer.offer.price).contains(where: { $0.id == cents }), allow(cents)
                else { return }
                makeAsked(offer, photo: offer.offer.photo, in: change)
            case (.photo(let offer), let photo):
                guard offer.offer.photos.prefix(ChangeText.maximumPhotos).indices.contains(photo) else { return }
                makeAsked(offer, photo: photo, in: change)
            }
        }

        private func makeAsked(_ offer: PieceChangeOffer, photo: Int, in change: ChangeSession.Change) {
            guard let services = listingServices, let parser = editParser,
                let changer = pieceChanger(services, parser)
            else { return }
            sayChange(change.id, change.itemIDs, .working, ChangeText.line(.makingModel))
            var offer = offer
            offer.offer.photo = photo
            beginRun(change.id) { studio, run in
                await studio.changeEnded(await changer.make(offer, photo: photo), change.id, run: run)
            }
        }

        // MARK: What was shown

        /// Undo, or back to the last kept piece: what is being worked out stops too.
        private func stepBack(_ id: UUID, _ step: @escaping (inout ChangeSession.Change) -> Void) {
            stopRun(of: id)
            spoken.asks[id] = nil
            spoken.session?.update(id, step)
            Task {
                await refreshSpokenChanges()
                await waitForAnchoredSends()
                sayWhereItStands(id, line: ChangeText.oldOneBack)
            }
        }

        /// Turns the product shown half round, its turn saved with its model as the preview's Turn saves it (decision
        /// 1896); any other piece is turned where it stands.
        private func turnChange(_ id: UUID) async {
            guard let change = spoken.session?.change(id), spoken.tasks[id] == nil else { return }
            // A picture turns on its wall, not to face it.
            if case .product(var piece)? = change.trail.shown,
                case .picture(let picture, let quarterTurns, let file)? = piece.item.look
            {
                piece.item.state = .ready(.picture(picture, quarterTurns: (quarterTurns + 2) % 4, file: file))
                spoken.session?.update(id) { $0.trail.replaceShown(.product(piece)) }
                return await refreshSpokenChanges()
            }
            guard case .product(var piece)? = change.trail.shown, let entry = piece.entry,
                case .model(let entryID, let source, let turn, _)? = piece.item.look, let folder = spoken.folder,
                let catalog = listingServices?.catalog, let model = catalog.modelURL(for: entry)
            else {
                guard let layout = spoken.composed?.layout ?? spokenLayoutSession?.layout else { return }
                guard !change.itemIDs.contains(where: { layout.item($0)?.mount == .wall }) else {
                    return sayWhereItStands(id, line: ChangeText.hangsOnTheWall, failed: true)
                }
                let turns = change.itemIDs.compactMap { itemID in
                    layout.item(itemID).map {
                        EditOperation.rotate(itemID: itemID, yawDegrees: Angle.normalized($0.yawDegrees + 180))
                    }
                }
                guard !turns.isEmpty else { return }
                return await showResult(
                    .edit(turns, title: ChangeText.turned), in: id, run: spoken.runs[id, default: 0])
            }
            let written = await Self.turnedModel(
                model, from: turn, trying: [180, 90, 270], size: piece.item.piece.size, name: piece.item.piece.id,
                in: folder, savingTo: catalog, entryID: entryID)
            guard spoken.session?.change(id)?.trail.shown == .product(piece), let written else { return }
            piece.item.state = .ready(.model(entryID: entryID, source: source, turn: written.turn, file: written.file))
            spoken.session?.update(id) { $0.trail.replaceShown(.product(piece)) }
            await refreshSpokenChanges()
        }

        /// Works the room out again from the layout as it stands and the changes, and sends it; each waits for the one
        /// before.
        func refreshSpokenChanges() async {
            let before = spoken.refresh
            let task = Task { [weak self] in
                await before?.value
                await self?.workOutSpokenRoom()
            }
            spoken.refresh = task
            await task.value
        }

        private func workOutSpokenRoom() async {
            guard let changes = spoken.session, let session = spokenLayoutSession else { return }
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            guard changes.hasProposals else {
                forgetSpokenRoom()
                return sendActiveLayoutAnchored()
            }
            let made = await Task.detached(priority: .userInitiated) {
                let composed = changes.composed(on: layout, room: room, profile: profile)
                return (
                    composed,
                    RuleCatalog.standard.evaluate(prepared: room, layout: composed.layout, profile: profile)
                )
            }.value
            guard spoken.session?.roomSlug == changes.roomSlug, spoken.session?.variant == changes.variant else {
                return
            }
            spoken.composed = made.0
            spoken.basis = layout
            spoken.basisRoom = room.room
            spoken.report = made.1
            for id in made.0.ended {
                guard let change = spoken.session?.change(id) else { continue }
                stopRun(of: id)
                spoken.session?.remove(id)
                spoken.asks[id] = nil
                sayChange(id, change.itemIDs, .ended, ChangeText.gone)
            }
            if spoken.session?.hasProposals != true { forgetSpokenRoom() }
            sendActiveLayoutAnchored()
        }

        private func forgetSpokenRoom() {
            spoken.composed = nil
            spoken.basis = nil
            spoken.basisRoom = nil
            spoken.report = nil
        }

        /// The room with the changes in it to send in place of `session`'s layout; nil to send the layout itself. When it
        /// was worked out from another layout or room, it is worked out again and then sent, and nothing goes now.
        func spokenRoomToSend(room slug: String, variant: String, session: EditSession) -> SpokenRoomToSend {
            guard spokenTarget == CommitTarget(room: slug, variant: variant), let composed = spoken.composed else {
                return .layout
            }
            guard spoken.basis == session.layout, spoken.basisRoom == session.room.room else {
                if !spoken.isKeeping { Task { await refreshSpokenChanges() } }
                return .later
            }
            return .composed(composed)
        }

        enum SpokenRoomToSend {
            case layout
            case composed(ChangeSession.Composed)
            case later
        }

        /// The layout or its room changed in this window: the changes are worked out on it again.
        func spokenLayoutChanged(room slug: String, variant: String) {
            // Keep works the room out itself once its step is in.
            guard spokenTarget == CommitTarget(room: slug, variant: variant) else { return }
            sayThumbs()
            guard
                spoken.session?.hasProposals == true || spoken.composed != nil, !spoken.isKeeping
            else { return }
            Task { await refreshSpokenChanges() }
        }

        // MARK: Saying

        private func sayChange(
            _ id: UUID, _ itemIDs: [String], _ phase: ChangeState.Phase, _ line: String,
            product: ChangeState.Product? = nil, choices: [ChangeState.Choice] = [], canUndo: Bool? = nil
        ) {
            let state = ChangeState(
                id: id, itemIDs: itemIDs, phase: phase, line: ChangeText.cut(line), product: product, choices: choices,
                canUndo: canUndo ?? (spoken.session?.change(id)?.trail.canUndo == true))
            // One that ended is not said again.
            let isOver = phase == .ended || phase == .kept
            spoken.states[id] = isOver ? nil : state
            if isOver { spoken.over[id] = itemIDs }
            say(state)
        }

        private func say(_ state: ChangeState) {
            guard let viewer = anchoredViewerIfMade else { return }
            let before = spokenSaying
            spokenSaying = Task {
                await before?.value
                await viewer.say(.state(state))
            }
            // The piece shown may be another now.
            sayThumbs()
        }

        private func repeatWorking(_ id: UUID) {
            guard let state = spoken.states[id], state.phase == .working else { return }
            sayChange(id, state.itemIDs, .working, state.line)
        }

        /// Says what is shown for change `id` now: its product, its edit, or that its piece is as it was. `line` says
        /// why nothing new came.
        private func sayWhereItStands(_ id: UUID, line: String? = nil, failed: Bool = false) {
            guard let change = spoken.session?.change(id) else { return }
            guard change.trail.canUndo else {
                return sayChange(id, change.itemIDs, failed ? .failed : .ended, line ?? ChangeText.oldOneBack)
            }
            let product = change.product.map { shownProduct($0, of: change) }
            var words = product?.name ?? ""
            if case .edit(_, let title)? = change.trail.shown { words = title }
            sayChange(
                id, change.itemIDs, failed ? .failed : .shown, failed ? line ?? words : words, product: product)
        }

        private func shownProduct(_ piece: ChangedPiece, of change: ChangeSession.Change) -> ChangeState.Product {
            let product = piece.item.candidate.product
            let names = PlanItemNames(layout: spoken.composed?.layout ?? piece.room.layout, pieceNames: pieceNames)
            let notes = ChangeText.notes(
                piece, moved: (spoken.composed?.moved[change.id] ?? []).map { names[$0] },
                problems: spoken.composed?.problems[change.id] ?? [])
            let credits = SuggestionAttribution.credits(for: product, registry: sourceRegistry())
            return ChangeState.Product(
                name: ChangeText.cut(product.name), maker: product.maker.map(ChangeText.cut),
                price: product.latestPrice.map { ChangeText.cut($0.price.words) },
                credit: credits.isEmpty ? nil : ChangeText.cut(credits.joined(separator: " ")),
                notes: notes.map(ChangeText.cut))
        }

        // MARK: Keep and discard

        /// Writes the changes `ids`, all of them when nil, each as one step that Undo takes back: its product becomes a
        /// piece of the house as the preview's Keep makes one (decision 1895).
        func keepChanges(_ ids: [UUID]? = nil) async { await startKeeping(ids).value }

        @discardableResult
        private func startKeeping(_ ids: [UUID]?) -> Task<Void, Never> {
            let before = spoken.keeping
            let number = UUID()
            spoken.keepsUnderWay.insert(number)
            let task = Task {
                defer {
                    spoken.keepsUnderWay.remove(number)
                    takeHeld()
                }
                await before?.value
                for id in ids ?? spoken.session?.changes.filter(\.trail.canUndo).map(\.id) ?? [] {
                    let isKept = await keepChange(id)
                    spoken.isKeeping = false
                    guard isKept else {
                        // An edit made meanwhile, which may be why, is worked in.
                        return await refreshSpokenChanges()
                    }
                }
            }
            spoken.keeping = task
            return task
        }

        private func keepChange(_ id: UUID) async -> Bool {
            await waitForQueuedCommits()
            guard !refusesWhileHouseMoves(), let changes = spoken.session,
                let change = changes.change(id), change.trail.canUndo, let target = spokenTarget,
                let session = spokenLayoutSession
            else { return false }
            stopRun(of: id)
            spoken.isKeeping = true
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            let composed = await Task.detached(priority: .userInitiated) {
                changes.composed(on: layout, room: room, profile: profile, only: [id])
            }.value
            guard composed.ended.isEmpty else {
                sayWhereItStands(id, line: ChangeText.gone, failed: true)
                return false
            }
            let products = change.product.map {
                [keptProduct($0.item, entry: $0.entry, catalog: listingServices?.catalog, now: Date())]
            }
            let catalog = pieceCatalog
            let library = surfaceImageLibrary
            let saved = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                Self.saveKept(products ?? [], in: catalog, images: library)
            }.value
            let kept: KeptPieces
            switch saved {
            case .success(let pieces): kept = pieces
            case .failure(let refusal):
                sayWhereItStands(id, line: refusal.reason, failed: true)
                notice = Notice(message: refusal.reason)
                return false
            }
            if !kept.added.isEmpty { reloadPieces(readingPlacements: false) }
            var next = composed.layout
            for index in next.items.indices {
                if let piece = next.items[index].pieceID, let real = kept.ids[piece] {
                    next.items[index].pieceID = real
                }
            }
            let request = ChangeText.requested(change, kept: kept.ids).map {
                EditRequestRecord(words: change.shownWords ?? change.words, requested: $0)
            }
            let final = next
            let outcome = await commit(to: target, source: .other) { session throws(EditSessionError) in
                guard session.layout == layout else { return nil }
                return try session.replace(
                    with: final, named: ChangeText.keepStep, actor: .user, request: request)
            }
            guard case .applied? = outcome else {
                let added = kept.added
                await Task.detached { for id in added { _ = try? catalog.remove(id) } }.value
                if !added.isEmpty { reloadPieces(readingPlacements: false) }
                sayWhereItStands(id, line: ProductPreviewText.layoutChanged, failed: true)
                return false
            }
            spoken.kept = spokenLayoutSession.map {
                .init(id: id, itemIDs: change.itemIDs, layout: $0.layout, undoCount: $0.undoCount)
            }
            spoken.session?.remove(id)
            spoken.isKeeping = false
            await refreshSpokenChanges()
            await waitForAnchoredSends()
            sayChange(id, change.itemIDs, .kept, ChangeText.kept, canUndo: true)
            for id in kept.added {
                guard let piece = pieces.first(where: { $0.id == id }) else { continue }
                recordUse(of: piece)
                judgeStyleAfterSave(id, isNew: true, modelChanged: false)
            }
            endIfNothingIsLeft()
            return true
        }

        /// Undo of the change kept last, while it is the layout's newest step.
        private func undoKept(_ id: UUID) async {
            await waitForQueuedCommits()
            guard let kept = spoken.kept, kept.id == id else {
                // Another was kept since.
                if let itemIDs = spoken.over[id] { sayChange(id, itemIDs, .failed, ChangeText.undoOnMac) }
                return
            }
            // Not the Edit menu's Undo, which is off under the Send sheet and in some views: this is one step the
            // headset names, of the layout it shows.
            let isUndone = Mutex(false)
            if let spokenTarget {
                _ = await commit(to: spokenTarget, source: .undo) { session throws(EditSessionError) in
                    guard session.layout == kept.layout, session.undoCount == kept.undoCount,
                        session.undoName == ChangeText.keepStep
                    else { return nil }
                    try session.undo()
                    isUndone.withLock { $0 = true }
                    return nil
                }
            }
            guard isUndone.withLock({ $0 }), spokenLayoutSession?.layout != kept.layout else {
                return sayChange(id, kept.itemIDs, .failed, ChangeText.undoOnMac)
            }
            if spoken.kept?.id == id { spoken.kept = nil }
            await waitForAnchoredSends()
            sayChange(id, kept.itemIDs, .ended, ChangeText.oldOneBack)
        }

        /// Discard in this window: every change not kept is gone, and the pieces are as the layout has them.
        func discardChanges() async {
            guard !spoken.isKeeping else { return }
            let changes = spoken.session?.changes ?? []
            for change in changes {
                stopRun(of: change.id)
                spoken.session?.remove(change.id)
                spoken.asks[change.id] = nil
            }
            await refreshSpokenChanges()
            await waitForAnchoredSends()
            for change in changes { sayChange(change.id, change.itemIDs, .ended, ChangeText.oldOneBack) }
            endIfNothingIsLeft()
        }

        /// With no headset on and none looked for, a session with nothing to keep has no more use.
        private func endIfNothingIsLeft() {
            guard anchoredSession == nil, spoken.lost == nil, spoken.session?.hasProposals != true else { return }
            endSpokenChanges()
        }

        /// Forgets every change. Models being paid for are finished and saved.
        func endSpokenChanges() {
            for task in spoken.tasks.values { task.cancel() }
            stopLookingForHeadset()
            if let awake = spoken.awake { ProcessInfo.processInfo.endActivity(awake) }
            let folder = spoken.folder
            spoken = SpokenChanges()
            guard let folder else { return }
            // A send under way may still read a model in it.
            let sender = anchoredSender
            Task {
                await sender?.waitUntilIdle()
                removePreviewFolder(folder)
            }
        }

        /// The room `slug`, or its layout `variant`, was deleted, and the changes to it with it.
        func forgetSpokenChanges(ofRoom slug: String, variant: String? = nil) {
            guard let target = spokenTarget, target.room == slug, variant == nil || variant == target.variant
            else { return }
            endSpokenChanges()
        }

        // MARK: A connection that drops

        /// The connection dropped with a change session on: the same headset is looked for, for ten minutes, while the
        /// changes go on.
        func lookForHeadset(_ info: AnchoredSessionInfo) {
            guard spoken.session != nil, !isStoppingToQuit else { return }
            // Found again and again and never able to take the room: another try changes nothing.
            guard spoken.fruitlessReturns < 3 else { return headsetGivenUp() }
            let viewer = anchoredViewer()
            spoken.lost = info
            let deadline = ContinuousClock.now + spokenSearchLimit
            let pause = spokenSearchPause
            spoken.search = Task { [weak self] in
                while !Task.isCancelled, ContinuousClock.now < deadline {
                    try? await Task.sleep(for: pause)
                    guard !Task.isCancelled else { return }
                    guard let name = try? await viewer.start() else { continue }
                    guard let self, !Task.isCancelled, self.spoken.lost != nil, self.selectedRoom == info.roomSlug,
                        let variant = self.activeVariant
                    else {
                        await viewer.stop()
                        return
                    }
                    self.spoken.lost = nil
                    self.spoken.search = nil
                    self.spoken.fruitlessReturns += 1
                    self.openAnchored(viewer, name: name, roomSlug: info.roomSlug, variant: variant)
                    return
                }
                guard !Task.isCancelled else { return }
                self?.headsetGivenUp()
            }
        }

        func stopLookingForHeadset() {
            spoken.search?.cancel()
            spoken.search = nil
            spoken.lost = nil
        }

        /// Ends the search while a connection is made, and waits for the try it has under way.
        func holdSearchForHeadset() async {
            spoken.resumes = spoken.lost ?? spoken.resumes
            spoken.endingSearch = spoken.search ?? spoken.endingSearch
            stopLookingForHeadset()
            await spoken.endingSearch?.value
        }

        /// The connection was not made: the headset is looked for as before.
        func resumeSearchForHeadset() {
            guard let info = spoken.resumes else { return }
            spoken.resumes = nil
            if anchoredSession == nil, spoken.lost == nil { lookForHeadset(info) }
        }

        /// The headset is not coming back, or was stopped here: the allowance ends with its session, and what is not kept
        /// stays to be kept or discarded.
        func headsetGivenUp() {
            stopLookingForHeadset()
            guard spoken.session != nil else { return }
            for id in Array(spoken.tasks.keys) { stopRun(of: id) }
            spoken.asks = [:]
            spoken.held = []
            spoken.fruitlessReturns = 0
            // A headset that comes back later hears of no question whose answer nothing waits for.
            for state in spoken.states.values where state.phase == .working || state.phase == .asking {
                sayWhereItStands(state.id, line: ChangeText.stopped)
            }
            spoken.session?.allowance = ChangeAllowance()
            if let awake = spoken.awake { ProcessInfo.processInfo.endActivity(awake) }
            spoken.awake = nil
            endIfNothingIsLeft()
        }

        // MARK: Paying

        /// Pays for the model `offer` needs, within the allowance and at its price or less, in the window's one line of
        /// generations. The caller may stop waiting; a model being made is finished and saved all the same.
        func makeSpokenModel(_ offer: PieceChangeOffer, photo: Int) async -> MadeModel {
            guard let folder = spoken.folder, !isStoppingToQuit, !Task.isCancelled else { return .canceled }
            guard let consent = await offer.job.confirm(photo: photo) else {
                return .failed(ProductPreviewText.priceChanged)
            }
            guard consent.estimate.currency == offer.offer.price.currency,
                consent.estimate.amount <= offer.offer.price.amount,
                let cents = ChangeAllowance.cents(consent.estimate)
            else { return .failed(ProductPreviewText.priceChanged) }
            let keys = Set(await offer.job.identifiers.map(\.key))
            guard spoken.folder == folder, !isStoppingToQuit, !Task.isCancelled else { return .canceled }
            let id = UUID()
            guard spoken.session?.allowance.reserve(cents, for: id) == true else { return .overAllowance }
            let (made, signal) = AsyncStream.makeStream(of: MadeModel.self)
            previewGenerations[id] = PreviewGeneration(
                previewID: id, rowID: "", productKeys: keys, name: offer.item.name, job: offer.job,
                work: .make(consent), folder: folder,
                ended: { [weak self] result in
                    await self?.spokenModelEnded(result, id: id, job: offer.job, name: offer.item.name, signal)
                })
            Task { await sayTerms() }
            if generationLine.request(id) { startGeneration(id) }
            for await answer in made { return answer }
            // Nobody waits for it any more: one not started leaves the line unpaid.
            if previewTasks[id] == nil, let waiting = previewGenerations.removeValue(forKey: id) {
                spoken.session?.allowance.settle(id, charged: 0)
                productLeft(waiting.productKeys, by: id)
                for next in generationLine.finish(id) { startGeneration(next) }
            }
            return .canceled
        }

        private func spokenModelEnded(
            _ result: Result<CatalogEntry, ListingFailure>, id: UUID, job: ListingJob, name: String,
            _ signal: AsyncStream<MadeModel>.Continuation
        ) async {
            defer { signal.finish() }
            switch result {
            case .success(let entry):
                var charged: Int?
                if case .generated(_, _, _, let cost, _) = entry.provenance { charged = ChangeAllowance.cents(cost) }
                spoken.session?.allowance.settle(id, charged: charged)
                signal.yield(.made(entry))
            case .failure(let failure):
                // Nil counts the whole price: what may have been charged is never spent twice.
                var charged: Int?
                switch failure {
                case .canceled, .capReached, .alreadyGenerating, .generation(.busy), .generation(.noKey),
                    .generation(.rejected):
                    charged = 0
                case .canceledAfterCharge: break
                default:
                    if case .nothingCharged = await job.afterFailedGeneration(failure) { charged = 0 }
                }
                spoken.session?.allowance.settle(id, charged: charged)
                let words = failure == .alreadyGenerating ? ChangeText.madeElsewhere(name) : failure.description
                if case .terminated = signal.yield(failure == .canceled ? .canceled : .failed(words)), charged != 0,
                    !isStoppingToQuit
                {
                    notice = Notice(message: ProductPreviewText.failedLater(name, words))
                }
            }
            await sayTerms()
        }
    }

    /// Pays for a change's model through the window.
    struct SpokenModelMaker: ChangeModelMaking {
        weak var studio: StudioModel?

        func make(_ offer: PieceChangeOffer, photo: Int) async -> MadeModel {
            await studio?.makeSpokenModel(offer, photo: photo) ?? .canceled
        }
    }

    /// A photo made small enough to send to the headset, where it is shown and never saved.
    enum ChangeThumbnail {
        static func jpeg(of file: URL, side: Int = 480) -> Data? {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side,
            ]
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return nil }
            let data = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(
                destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
            guard CGImageDestinationFinalize(destination), data.length <= ChangeState.maximumThumbnail else {
                return side > 120 ? jpeg(of: file, side: side / 2) : nil
            }
            return data as Data
        }
    }
#endif
