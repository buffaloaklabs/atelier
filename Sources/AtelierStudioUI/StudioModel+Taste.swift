#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Recording the owner's choices in the taste log (decision 1246): a designer or critique result kept, discarded or
    /// edited by hand, a suggested product used or dismissed, and a style chosen for a piece.
    ///
    /// Everything is written through `taste`, which is `nil` in tests and in every launch that is not the owner's own
    /// (`StudioApp.servicesForLaunch`), and then nothing is recorded. Every write goes through one chain, in the order
    /// asked and off the main actor, and reads what it depends on inside its turn, so two writes never both record one
    /// result. A write that fails never holds back what the owner did: it is one notice per launch.
    extension StudioModel {
        /// Where a commit comes from, which tells a hand edit from the rest.
        enum CommitSource: Sendable {
            /// The person's own edit. It is a hand edit when it changes the layout's items; a style, a finish or a room
            /// type changes none.
            case hand
            /// A repair or an improvement accepted, or a piece deleted from the catalog, which clears it from the
            /// layouts that name it.
            case other
            case undo
            case redo
        }

        /// Where an event happened, as every line of the log names it.
        struct TastePlace: Sendable {
            var date = Date()
            var house: String
            var room: String
            var roomType: RoomType

            func event(_ kind: TasteEvent.Kind, variant: String? = nil) -> TasteEvent {
                TasteEvent(date: date, house: house, room: room, roomType: roomType, variant: variant, kind: kind)
            }
        }

        /// The hand edits made to one layout since it was shown.
        struct HandEditSession: Sendable {
            var slug: String
            var variant: String
            /// The layout before the first hand edit.
            var start: Layout
            /// The layout after the last commit to it, whoever made that one.
            var latest: Layout
            var room: PreparedRoom
        }

        /// What the window keeps for recording.
        struct TasteState {
            /// The last write queued; each waits for the one before it.
            var writes: Task<Void, Never>?
            var pendingWrites = 0
            /// The shown layout's hand edits; `nil` until the first one.
            var handEdits: HandEditSession?
            /// The names of the undo steps that are not hand edits, so undoing or redoing one is not a hand edit either.
            var otherSteps: Set<String> = []
            /// Whether a failed write has been told this launch.
            var toldProblem = false
            /// The layouts edited by hand this launch, by `StudioModel.key`. Their first edit records them as kept, so
            /// the sweep passes them over.
            var editedByHand: Set<String> = []
            /// Goes up when a quit begins, which stops the sweeps queued before it.
            var sweepGeneration = 0
        }

        // MARK: Writing

        private func tastePlace(room slug: String, type: RoomType) -> TastePlace {
            TastePlace(house: TasteHouseKey.of(houseName: houseName), room: slug, roomType: type)
        }

        /// Records `kind` in the room open; with none open, as when a piece's style is chosen in an empty house, the
        /// room is empty. `kept` and `discarded` need their variant's name and are recorded by this file alone.
        func recordTaste(_ kind: TasteEvent.Kind) {
            let event = tastePlace(room: openRoom?.slug ?? "", type: openRoom?.room.room.roomType ?? .unspecified)
                .event(kind)
            writeTaste { try $0.append(event) }
        }

        /// Queues `work` behind every write queued before it and runs it off the main actor; nothing with no store.
        private func writeTaste(_ work: @escaping @Sendable (any TasteRecording) async throws -> Void) {
            guard let taste else { return }
            let previous = tasteState.writes
            tasteState.pendingWrites += 1
            tasteState.writes = Task { [weak self] in
                await previous?.value
                let problem = await Task.detached(priority: .utility) { () -> String? in
                    do {
                        try await work(taste)
                        return nil
                    } catch {
                        return String(describing: error)
                    }
                }.value
                self?.tasteWriteEnded(problem)
            }
        }

        private func tasteWriteEnded(_ problem: String?) {
            tasteState.pendingWrites -= 1
            guard let problem else { return }
            tasteProblem = problem
            // It never replaces another notice. A failure not told is told the next time.
            guard !tasteState.toldProblem, notice == nil else { return }
            tasteState.toldProblem = true
            notice = Notice(message: "Drawing Room could not record your choice: \(problem)")
        }

        /// Returns once every write queued so far, and any queued while it waits, has ended.
        func waitForTasteWrites() async {
            while let writes = tasteState.writes {
                await writes.value
                if tasteState.writes == writes { return }
            }
        }

        /// Goes on from `other`, the model of the house this window showed before: its writes end first, and a failure
        /// it told is not told again.
        func continueTaste(from other: StudioModel?) {
            guard let other else { return }
            tasteState.toldProblem = other.tasteState.toldProblem
            guard other.tasteState.pendingWrites > 0 else { return }
            tasteState.writes = other.tasteState.writes
            writeTaste { _ in }
        }

        // MARK: Kept and discarded results

        /// Whether `events` hold a `discarded` event of `run`'s result `variant`, or with `orKept` a `kept` one.
        private nonisolated static func isRecorded(
            run: String, variant: String, at place: TastePlace, in events: [TasteEvent], orKept: Bool
        ) -> Bool {
            events.contains { event in
                guard event.house == place.house, event.room == place.room, event.variant == variant else {
                    return false
                }
                switch event.kind {
                case .discarded(_, let recorded): return recorded == run
                case .kept(_, let recorded): return orKept && recorded == run
                case .handEdited, .rated, .suggestionUsed, .suggestionDismissed, .pieceStyleChosen: return false
                }
            }
        }

        /// The run that saved `variant` in the room `slug`; `nil` when none did.
        private nonisolated static func run(
            savedAs variant: String, room slug: String, in library: DesignRunLibrary
        ) -> String? {
            TasteRunIndex(records: library.records(forRoom: slug).records).run(savedAs: variant)
        }

        /// A layout about to be deleted.
        struct TasteDeletion: Sendable {
            var variant: String
            var layout: Layout
            var room: Room
            var slug: String
        }

        /// What `recordDeletion(_:)` needs of `variant`, read before the store removes its file; `nil` with no taste
        /// store or when the file cannot be read.
        func tasteDeletion(of variant: String, in open: OpenRoom) -> TasteDeletion? {
            guard taste != nil, let layout = try? open.store.layout(variant: variant) else { return nil }
            return TasteDeletion(variant: variant, layout: layout, room: open.room.room, slug: open.slug)
        }

        /// The layout was deleted: `discarded`, once, when a run made it, whether or not `kept` was recorded before.
        func recordDeletion(_ deletion: TasteDeletion?) {
            guard let deletion else { return }
            let place = tastePlace(room: deletion.slug, type: deletion.room.roomType)
            let library = DesignRunLibrary(house: house)
            writeTaste { taste in
                guard let run = Self.run(savedAs: deletion.variant, room: deletion.slug, in: library),
                    !Self.isRecorded(
                        run: run, variant: deletion.variant, at: place, in: try taste.events().events, orKept: false)
                else { return }
                let snapshot = try TasteSnapshot.make(room: deletion.room, layout: deletion.layout)
                try taste.append(place.event(.discarded(snapshot, run: run), variant: deletion.variant))
            }
        }

        /// Records as kept the open room's designer results that have been there for a day (`TasteSweep`), each measured
        /// as it is now, and returns once they are written.
        func sweepKeptResults() async {
            queueKeptSweep()
            await waitForTasteWrites()
        }

        /// Queues the sweep, as a room's evaluation does when it ends. A layout that cannot be read or measured is
        /// passed over, and is due again the next time. So is one edited by hand, or any while a commit is queued, so
        /// that `kept` never measures an edit as the layout a run made; and a quit stops the sweep, so that the events
        /// behind it are written.
        func queueKeptSweep() {
            guard taste != nil, let openRoom else { return }
            let room = openRoom.room.room
            let store = openRoom.store
            let place = tastePlace(room: openRoom.slug, type: room.roomType)
            let library = DesignRunLibrary(house: house)
            let generation = tasteState.sweepGeneration
            writeTaste { [weak self] taste in
                let records = library.records(forRoom: place.room).records
                guard !records.isEmpty, let manifest = try? store.manifest() else { return }
                let due = TasteSweep.due(
                    records: records, variants: Set(manifest.variants.map(\.name)), events: try taste.events().events,
                    house: place.house, room: place.room, since: try taste.learned().historyDeletedAt, now: place.date)
                for result in due {
                    guard await self?.tasteState.sweepGeneration == generation else { return }
                    // Asked after the file is read: an edit that lands later is not in what was read.
                    guard let layout = try? store.layout(variant: result.variant),
                        await self?.isUneditedByHand(result.variant, room: place.room) == true,
                        let snapshot = try? TasteSnapshot.make(room: room, layout: layout)
                    else { continue }
                    try taste.append(place.event(.kept(snapshot, run: result.run), variant: result.variant))
                }
            }
        }

        private func isUneditedByHand(_ variant: String, room slug: String) -> Bool {
            queuedCommitCount == 0 && !tasteState.editedByHand.contains(StudioModel.key(slug, variant))
        }

        // MARK: Hand edits

        /// A commit to `variant` landed, taking `before` to `after`. The first hand edit records the result as kept, as
        /// it was before the edit, and starts the layout's session of hand edits, which goes on until another layout is
        /// shown (`layoutShown()`), a repair or another commit that is not a hand edit lands, the window closes or the
        /// app quits.
        func tasteCommitted(
            from before: EditSession, to after: EditSession, room slug: String, variant: String, source: CommitSource
        ) {
            guard taste != nil else { return }
            // A change of the room's type leaves the layout as it is, and the session is measured in the room it ends in.
            if tasteState.handEdits?.slug == slug { tasteState.handEdits?.room = after.room }
            guard before.layout != after.layout else { return }
            let isByHand: Bool
            switch source {
            case .hand: isByHand = true
            case .other:
                if let name = after.undoName { tasteState.otherSteps.insert(name) }
                isByHand = false
            case .undo: isByHand = before.undoName.map(tasteState.otherSteps.contains) != true
            case .redo: isByHand = before.redoName.map(tasteState.otherSteps.contains) != true
            }
            if var edits = tasteState.handEdits, edits.slug == slug, edits.variant == variant {
                if isByHand, edits.latest == before.layout {
                    edits.latest = after.layout
                    tasteState.handEdits = edits
                    return
                }
                // This commit is not a hand edit, or the layout was read again meanwhile, changed on another Mac.
                // Neither change is this person's own, so the session ends before it.
                closeHandEdits()
            }
            guard isByHand, before.layout.items != after.layout.items else { return }
            let edits = HandEditSession(
                slug: slug, variant: variant, start: before.layout, latest: after.layout, room: after.room)
            recordFirstEdit(edits, in: before.room.room)
            if activeTarget == CommitTarget(room: slug, variant: variant) {
                closeHandEdits()
                tasteState.handEdits = edits
            } else {
                // It landed after another layout was shown, so it is a session of its own.
                recordHandEdits(edits)
            }
        }

        /// The layout edited by hand is kept, as it was before the edit, when a run made it and neither `kept` nor
        /// `discarded` is recorded for it.
        private func recordFirstEdit(_ edits: HandEditSession, in room: Room) {
            tasteState.editedByHand.insert(StudioModel.key(edits.slug, edits.variant))
            let place = tastePlace(room: edits.slug, type: room.roomType)
            let library = DesignRunLibrary(house: house)
            writeTaste { taste in
                guard let run = Self.run(savedAs: edits.variant, room: edits.slug, in: library),
                    !Self.isRecorded(
                        run: run, variant: edits.variant, at: place, in: try taste.events().events, orKept: true)
                else { return }
                let snapshot = try TasteSnapshot.make(room: room, layout: edits.start)
                try taste.append(place.event(.kept(snapshot, run: run), variant: edits.variant))
            }
        }

        /// A layout is shown: the hand edits of another one end.
        func layoutShown() {
            guard let edits = tasteState.handEdits,
                activeTarget != CommitTarget(room: edits.slug, variant: edits.variant)
            else { return }
            closeHandEdits()
        }

        /// Ends the shown layout's session of hand edits and queues its event.
        func closeHandEdits() {
            guard let edits = tasteState.handEdits else { return }
            tasteState.handEdits = nil
            recordHandEdits(edits)
        }

        /// `handEdited` for a result a run made: the readings before and after, and what changed between the two. Nothing
        /// when the session changed no item in the end.
        private func recordHandEdits(_ edits: HandEditSession) {
            let place = tastePlace(room: edits.slug, type: edits.room.room.roomType)
            let library = DesignRunLibrary(house: house)
            writeTaste { taste in
                let changes = Self.itemChanges(from: edits.start, to: edits.latest)
                guard !changes.operations.isEmpty,
                    let run = Self.run(savedAs: edits.variant, room: edits.slug, in: library)
                else { return }
                try taste.append(
                    place.event(
                        .handEdited(
                            TasteEvent.HandEdit(
                                run: run, before: TendencyReadings.measure(edits.start, in: edits.room),
                                after: TendencyReadings.measure(edits.latest, in: edits.room),
                                operations: changes.operations, itemKinds: changes.kinds))))
            }
        }

        /// The names of the operations that take `before`'s items to `after`'s, and the kinds of those items. A change
        /// of style, finishes or coverings names no item and is left out.
        nonisolated static func itemChanges(
            from before: Layout, to after: Layout
        ) -> (operations: [String], kinds: [FurnitureKind]) {
            var operations: [String] = []
            var kinds: [FurnitureKind] = []
            for operation in LayoutDiff.operations(from: before, to: after) {
                let (name, itemID): (String, String)
                switch operation {
                case .move(let id, _): (name, itemID) = ("move", id)
                case .rotate(let id, _): (name, itemID) = ("rotate", id)
                case .remove(let id): (name, itemID) = ("remove", id)
                case .lock(let id): (name, itemID) = ("lock", id)
                case .unlock(let id): (name, itemID) = ("unlock", id)
                case .resize(let id, _): (name, itemID) = ("resize", id)
                case .place(let item): (name, itemID) = ("place", item.id)
                case .setPiece(let id, _): (name, itemID) = ("setPiece", id)
                case .setProfile, .setSurfaces, .setCoverings, .swap, .add, .restyle, .changeZoneIntent,
                    .tryAlternative:
                    continue
                }
                operations.append(name)
                if let item = after.item(itemID) ?? before.item(itemID) { kinds.append(item.kind) }
            }
            return (operations, kinds)
        }

        /// Ends the session of hand edits once the commits queued have landed, and returns once its event is written.
        func endHandEditSession() async {
            await waitForQueuedCommits()
            closeHandEdits()
            await waitForTasteWrites()
        }

        /// Whether a quit has something of the owner's taste to wait for.
        var hasTasteToWrite: Bool {
            taste != nil && (tasteState.handEdits != nil || tasteState.pendingWrites > 0 || queuedCommitCount > 0)
        }

        /// `endHandEditSession()` for a quit, given up after `bound`, so a slow disk does not hold the app open. A
        /// sweep under way stops at its next result, and what it did not reach stays due.
        func finishTaste(bound: Duration = .seconds(2)) async {
            tasteState.sweepGeneration += 1
            guard hasTasteToWrite else { return }
            // Not a task group, which would wait for the writes however long they take (decision 381).
            let (ended, signal) = AsyncStream.makeStream(of: Void.self)
            Task {
                await endHandEditSession()
                signal.yield()
            }
            let deadline = Task {
                try? await Task.sleep(for: bound)
                signal.yield()
            }
            for await _ in ended { break }
            deadline.cancel()
            signal.finish()
        }

        // MARK: Products and pieces

        /// A suggested product dismissed: its kind, its maker and the profiles it was judged typical of.
        func recordDismissal(of productID: String, in state: SuggestionSheetState) {
            guard let candidate = (state.candidates + state.sizeUnknown).first(where: { $0.product.id == productID }),
                let kind = candidate.product.kind
            else { return }
            let typical = (candidate.judgment?.verdicts ?? [:]).filter { $0.value == .typical }.keys.sorted()
            recordTaste(
                .suggestionDismissed(
                    TasteEvent.Product(kind: kind, maker: candidate.product.maker, typicalOf: typical)))
        }

        /// A suggested product's piece put on its item. Its styles are the piece's own, the owner's choice first, since
        /// the import does not keep the suggestion's judgment.
        func recordUse(of piece: Piece) {
            let typical = piece.style?.typicalProfiles(in: pieceStyleProfiles.map(\.id)) ?? []
            recordTaste(
                .suggestionUsed(TasteEvent.Product(kind: piece.kind, maker: piece.maker, typicalOf: typical)))
        }

        /// The owner's choice of a style for the piece `id`.
        func recordStyleChoice(_ choice: PieceStyle.Choice, of id: String) {
            guard let piece = pieces.first(where: { $0.id == id }) else { return }
            recordTaste(
                .pieceStyleChosen(
                    TasteEvent.PieceStyleChoice(
                        kind: piece.kind, typical: choice.typical, compatible: choice.compatible)))
        }
    }
#endif
