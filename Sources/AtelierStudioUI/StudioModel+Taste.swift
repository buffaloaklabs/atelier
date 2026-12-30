#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Recording the owner's choices in the taste log (decision 1246): a designer or critique result kept, discarded or
    /// edited by hand, a layout rated, a suggested product used or dismissed, and a style chosen for a piece.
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
            /// A repair, an improvement or a proposal of the designer conversation accepted (decision 1214), or a piece
            /// deleted from the catalog, which clears it from the layouts that name it.
            case other
            case undo
            case redo
            /// The profiles of a playbook read again (decision 1250): it changes no layout and writes nothing.
            case playbook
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
            /// The rating changes asked for and not yet written.
            var ratingsInFlight = 0
            /// The ratings as last read from the store, which the stars go back to when a change is not written.
            var storedRatings = TasteRatings()
            /// The thumbs, kept as the ratings are.
            var thumbsInFlight = 0
            var storedThumbs = TasteThumbs()
            /// The digest of each layout with a rating shown, by `StudioModel.key`, with the layout it is of, so a view
            /// update hashes nothing.
            var digests: [String: (layout: Layout, digest: String)] = [:]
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
                let failure = await Task.detached(priority: .utility) { () -> (any Error)? in
                    do {
                        try await work(taste)
                        return nil
                    } catch {
                        return error
                    }
                }.value
                self?.tasteWriteEnded(failure)
            }
        }

        /// Runs `work` in its turn in the line of writes and returns once it has ended, so nothing the window records
        /// lands in the middle of it. With no store there is no line, and it runs at once.
        func inTasteTurn(_ work: @escaping @Sendable () async -> Void) async {
            guard taste != nil else { return await work() }
            writeTaste { _ in await work() }
            await tasteState.writes?.value
        }

        private func tasteWriteEnded(_ failure: (any Error)?) {
            tasteState.pendingWrites -= 1
            guard let failure else { return }
            let problem = String(describing: failure)
            tasteProblem = problem
            // It never replaces another notice. A failure not told is told the next time.
            guard !tasteState.toldProblem, notice == nil else { return }
            tasteState.toldProblem = true
            notice = Notice(
                message: failure is TasteThumbs.NotHidden
                    ? problem : "Drawing Room could not record your choice: \(problem)")
        }

        /// Returns once every write queued so far, and any queued while it waits, has ended.
        func waitForTasteWrites() async {
            while let writes = tasteState.writes {
                await writes.value
                if tasteState.writes == writes { return }
            }
        }

        /// Goes on from `other`, the model of the house this window showed before: its writes end first, and a failure
        /// it told is not told again. Then the ratings are read. `other` is `nil` for the first house of a launch.
        func continueTaste(from other: StudioModel?) {
            if let other {
                tasteState.toldProblem = other.tasteState.toldProblem
                if other.tasteState.pendingWrites > 0 { tasteState.writes = other.tasteState.writes }
            }
            readRatings()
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
                case .handEdited, .rated, .suggestionUsed, .suggestionDismissed, .suggestionShownAgain,
                    .pieceStyleChosen, .pieceThumb:
                    return false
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
                    !Self.isDiscarded(run: run, variant: deletion.variant, at: place, in: try taste.events().events)
                else { return }
                let snapshot = try TasteSnapshot.make(room: deletion.room, layout: deletion.layout)
                try taste.append(place.event(.discarded(snapshot, run: run), variant: deletion.variant))
            }
        }

        /// The layout first named `name` was brought back, as `restored`: `kept` when a run made it and its last event says
        /// it was discarded, so a deletion taken back is not held against it (decision 2095).
        func recordRestoration(of name: String, as restored: String, room slug: String) {
            guard taste != nil, let store = try? house.store(forRoom: slug), let room = try? store.room(),
                let layout = try? store.layout(variant: restored)
            else { return }
            let place = tastePlace(room: slug, type: room.roomType)
            let library = DesignRunLibrary(house: house)
            writeTaste { taste in
                guard let run = Self.run(savedAs: name, room: slug, in: library),
                    Self.isDiscarded(run: run, variant: name, at: place, in: try taste.events().events)
                else { return }
                let snapshot = try TasteSnapshot.make(room: room, layout: layout)
                try taste.append(place.event(.kept(snapshot, run: run), variant: name))
            }
        }

        /// Whether the last of `events` about `run`'s result `variant` says it was discarded.
        private nonisolated static func isDiscarded(
            run: String, variant: String, at place: TastePlace, in events: [TasteEvent]
        ) -> Bool {
            let last = events.last {
                isRecorded(run: run, variant: variant, at: place, in: [$0], orKept: true)
            }
            return last.map { isRecorded(run: run, variant: variant, at: place, in: [$0], orKept: false) } ?? false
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
            case .playbook: return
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
        /// of style, finishes or coverings, or a finding ignored or restored, names no item and is left out.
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
                case .stand(let id, _, _): (name, itemID) = ("stand", id)
                case .setSeatHeight(let id, _): (name, itemID) = ("setSeatHeight", id)
                case .setProfile, .setSurfaces, .setCoverings, .setZonePurpose, .swap, .add, .restyle,
                    .changeZoneIntent, .tryAlternative, .ignoreFinding, .restoreFinding:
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
            taste != nil
                && (tasteState.handEdits != nil || tasteState.pendingWrites > 0 || queuedCommitCount > 0
                    || hasUnsavedRatingNote)
        }

        /// Whether a note is typed that differs from the one its rating has.
        private var hasUnsavedRatingNote: Bool {
            guard let draft = ratingNoteDraft, let shown = ratings.ratings[ratingKey(ofLayout: draft.layout)] else {
                return false
            }
            return shown.note != TasteRatings.Entry.note(from: draft.text)
        }

        /// `endHandEditSession()` for a quit, given up after `bound`, so a slow disk does not hold the app open. A
        /// sweep under way stops at its next result, and what it did not reach stays due. A rating's note still being
        /// typed is saved first (decision 1482).
        func finishTaste(bound: Duration = .seconds(2)) async {
            tasteState.sweepGeneration += 1
            guard hasTasteToWrite else { return }
            if let draft = ratingNoteDraft { saveRatingNote(draft.text, ofLayout: draft.layout) }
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

        // MARK: Ratings (decision 1247)

        /// Whether layouts have ratings to show: with no store, neither the stars nor Layout > Rate are there.
        var keepsRatings: Bool { taste != nil }

        /// Whether the active layout may be rated: not during a drag, in Compare All or the import mode, or behind a
        /// sheet.
        var canRate: Bool {
            keepsRatings && session != nil && mode == .edit && !isDragging && !isPresentingSheet
        }

        /// The key in `ratings.json` of the layout `StudioModel.key` names `layout`. A room's slug has no slash.
        private func ratingKey(ofLayout layout: String) -> String {
            let parts = layout.split(separator: "/", maxSplits: 1).map(String.init)
            return TasteRatings.key(
                house: TasteHouseKey.of(houseName: houseName), room: parts.first ?? "",
                variant: parts.count > 1 ? parts[1] : "")
        }

        /// The rating of `variant` in the room selected: `stale` when the layout is not the one rated. `none` without a
        /// rating, and for a layout neither open nor in Compare All's table.
        func ratingState(variant: String) -> TasteRatingState {
            guard keepsRatings, let selectedRoom else { return .none }
            let key = StudioModel.key(selectedRoom, variant)
            guard let entry = ratings.ratings[ratingKey(ofLayout: key)],
                let layout = sessions[key]?.layout ?? comparisonLayouts[variant]
            else { return .none }
            return tasteDigest(of: layout, key: key) == entry.digest
                ? .current(stars: entry.stars, note: entry.note) : .stale(stars: entry.stars, note: entry.note)
        }

        private func tasteDigest(of layout: Layout, key: String) -> String {
            if let known = tasteState.digests[key], known.layout == layout { return known.digest }
            let digest = TasteSnapshot.digest(of: layout)
            tasteState.digests[key] = (layout, digest)
            return digest
        }

        /// Whether Compare All shows its Stars row: a layout in the table has a rating.
        var comparesRatings: Bool {
            comparison?.columns.contains { ratingState(variant: $0.id) != .none } == true
        }

        /// Rates the active layout as it is once the commits queued have landed, `nil` clearing its rating, and returns
        /// once that is written: `ratings.json`, then the log. Without a `note` the rating keeps the one it has. The
        /// stars shown change at once. The same rating again writes nothing.
        func rate(_ stars: Int?, note: String? = nil) async {
            guard canRate, let target = activeTarget, let session,
                stars.map(TasteRatings.Entry.starRange.contains) != false
            else { return }
            let key = StudioModel.key(target.room, target.variant)
            let rated = ratingKey(ofLayout: key)
            let shown = ratings.ratings[rated]
            guard stars != nil || shown != nil else { return }
            let note = note.map(TasteRatings.Entry.note(from:))
            let place = tastePlace(room: target.room, type: session.room.room.roomType)
            ratings.ratings[rated] = stars.map {
                TasteRatings.Entry(
                    stars: $0, note: note ?? shown?.note ?? "", digest: tasteDigest(of: session.layout, key: key),
                    ratedAt: place.date)
            }
            // The layout is taken when the commits queued now have landed, however long the writes before this one
            // take, so an edit made later is not the layout rated.
            let queued = commits
            let landed = Task { () -> (layout: Layout, room: Room) in
                await queued?.value
                let landed = sessions[key] ?? session
                let digest = tasteDigest(of: landed.layout, key: key)
                if stars != nil, ratings.ratings[rated]?.digest != digest { ratings.ratings[rated]?.digest = digest }
                return (landed.layout, landed.room.room)
            }
            changeRating { taste in
                let (layout, room) = await landed.value
                var place = place
                place.roomType = room.roomType
                let before = try taste.ratings().ratings[rated]
                let digest = TasteSnapshot.digest(of: layout)
                let entry = stars.map {
                    TasteRatings.Entry(
                        stars: $0, note: note ?? before?.note ?? "", digest: digest, ratedAt: place.date)
                }
                let snapshot: TasteSnapshot?
                if let entry {
                    if let before, entry.isSameRating(as: before) { return }
                    snapshot = try TasteSnapshot.make(room: room, layout: layout)
                } else {
                    guard let before else { return }
                    // The rating cleared is the one of the layout as it was rated, which the fit finds by its digest.
                    // Without that one in the log there is nothing there to clear.
                    snapshot = Self.lastRating(of: before.digest, in: try taste.events().events)?.rating.snapshot
                }
                let event = snapshot.map {
                    place.event(.rated(TasteEvent.Rating(stars: stars, note: entry?.note ?? "", snapshot: $0)))
                }
                try Self.write(entry, over: before, forKey: rated, logging: event, to: taste)
            }
            await waitForTasteWrites()
        }

        /// The note shown for the layout `StudioModel.key` names `layout`; empty without a rating.
        func ratingNote(ofLayout layout: String) -> String {
            ratings.ratings[ratingKey(ofLayout: layout)]?.note ?? ""
        }

        /// Queues `text` as the note of the rating of `layout`, a `StudioModel.key`, whichever layout is shown by now.
        /// Its stars and the layout they are of stay as they are, so a rating from before the edits stays one. Nothing
        /// without a rating or with the note it has.
        func saveRatingNote(_ text: String, ofLayout layout: String) {
            let rated = ratingKey(ofLayout: layout)
            let note = TasteRatings.Entry.note(from: text)
            guard keepsRatings, let shown = ratings.ratings[rated], shown.note != note else { return }
            ratings.ratings[rated]?.note = note
            let date = Date()
            changeRating { taste in
                guard let before = try taste.ratings().ratings[rated], before.note != note else { return }
                var entry = before
                entry.note = note
                // The event repeats the measurements of the rating it changes. Without that one in the log, the note is
                // in `ratings.json` alone.
                let event = Self.lastRating(of: entry.digest, in: try taste.events().events).map { last in
                    TasteEvent(
                        date: date, house: last.event.house, room: last.event.room, roomType: last.event.roomType,
                        kind: .rated(
                            TasteEvent.Rating(stars: entry.stars, note: note, snapshot: last.rating.snapshot)))
                }
                try Self.write(entry, over: before, forKey: rated, logging: event, to: taste)
            }
        }

        /// Writes `entry` to `ratings.json` in place of `before`, `nil` for none, and then `event` to the log. When the
        /// log refuses the event, `before` is put back, so the stars shown are never ones the fit does not have.
        private nonisolated static func write(
            _ entry: TasteRatings.Entry?, over before: TasteRatings.Entry?, forKey key: String,
            logging event: TasteEvent?, to taste: any TasteRecording
        ) throws {
            try taste.setRating(entry, forKey: key)
            guard let event else { return }
            do {
                try taste.append(event)
            } catch {
                try? taste.setRating(before, forKey: key)
                throw error
            }
        }

        /// The latest rating set in the studio of the layout whose digest is `digest`.
        private nonisolated static func lastRating(
            of digest: String, in events: [TasteEvent]
        ) -> (event: TasteEvent, rating: TasteEvent.Rating)? {
            for event in events.reversed() {
                if case .rated(let rating) = event.kind, rating.evalRun == nil, rating.snapshot.digest == digest {
                    return (event, rating)
                }
            }
            return nil
        }

        /// Queues a change of a rating, and reads the ratings again after it, written or not.
        private func changeRating(_ change: @escaping @Sendable (any TasteRecording) async throws -> Void) {
            tasteState.ratingsInFlight += 1
            // Holds the model, so a rating asked for as the window goes to another house is still written.
            writeTaste { taste in
                let result: Result<Void, any Error>
                do {
                    result = .success(try await change(taste))
                } catch {
                    result = .failure(error)
                }
                await self.ratingsRead(try? taste.ratings(), endsChange: true)
                try result.get()
            }
        }

        /// The house is called `name` now, renamed here or on another Mac. Its ratings and its part of the log move to
        /// the new name's key, behind every write queued under the old one (decision 1481).
        func adoptHouseName(_ name: String) {
            guard name != houseName else { return }
            let old = TasteHouseKey.of(houseName: houseName)
            let new = TasteHouseKey.of(houseName: name)
            houseName = name
            guard keepsRatings else { return }
            let slugs = Set(rooms.map(\.id))
            ratings.renameHouse(from: old, to: new, rooms: slugs)
            thumbs.renameHouse(from: old, to: new)
            changeRating { try $0.renameHouse(from: old, to: new, rooms: slugs) }
            changeThumb { _ in }
        }

        /// A thumb's line of the log, in the room open.
        func thumbEvent(_ thumb: TasteEvent.PieceThumb) -> TasteEvent {
            tastePlace(room: openRoom?.slug ?? "", type: openRoom?.room.room.roomType ?? .unspecified)
                .event(.pieceThumb(thumb))
        }

        /// Queues a change of a thumb, and reads the thumbs again after it, written or not (decision 2121).
        func changeThumb(_ change: @escaping @Sendable (any TasteRecording) throws -> Void) {
            tasteState.thumbsInFlight += 1
            writeTaste { taste in
                let result = Result { try change(taste) }
                await self.thumbsRead(try? taste.thumbs(), endsChange: true)
                try result.get()
            }
        }

        private func thumbsRead(_ read: TasteThumbs?, endsChange: Bool) {
            if endsChange { tasteState.thumbsInFlight -= 1 }
            if let read { tasteState.storedThumbs = read }
            guard tasteState.thumbsInFlight == 0 else { return }
            let changed = thumbs != tasteState.storedThumbs
            if changed {
                thumbs = tasteState.storedThumbs
                sayThumbs()
            }
            // What is listed on the Mac follows, now that what the thumb hides is written.
            guard endsChange || changed else { return }
            rebuildProductPlan()
            refreshSuggestions()
        }

        /// Queues a reading of the ratings and the thumbs. A file that cannot be read shows none, and is told when a rating is set.
        func readRatings() {
            writeTaste { [weak self] taste in
                await self?.ratingsRead(try? taste.ratings(), endsChange: false)
                await self?.thumbsRead(try? taste.thumbs(), endsChange: false)
            }
        }

        /// The ratings shown are the store's once no change is on its way; `read` is `nil` when they could not be read.
        private func ratingsRead(_ read: TasteRatings?, endsChange: Bool) {
            if endsChange { tasteState.ratingsInFlight -= 1 }
            if let read { tasteState.storedRatings = read }
            if tasteState.ratingsInFlight == 0, ratings != tasteState.storedRatings {
                ratings = tasteState.storedRatings
            }
        }

        // MARK: The playbook, read again (decision 1250)

        /// Reads the playbook again, after a target was accepted or removed in Settings' Taste tab, and judges again
        /// every layout whose profile changed. Readings asked for together run one after the other. With no playbook
        /// found, or one that does not load, the window keeps the playbook it has and says so.
        ///
        /// A designer or critique run under way keeps the playbook it started with. The pieces' style needs nothing:
        /// `PieceStyleBlend` reads the profiles' IDs and the pieces' judgments and no target (decision 1076).
        func reloadPlaybook() async {
            let previous = playbookReload
            let task = Task { [weak self] in
                await previous?.value
                await self?.readPlaybookAgain()
            }
            playbookReload = task
            await task.value
        }

        private func readPlaybookAgain() async {
            guard let playbookLoader else { return }
            switch await Task.detached(priority: .userInitiated, operation: { playbookLoader() }).value {
            case .success(let next)?: await adoptPlaybook(next)
            case .failure(let error)?:
                notice = Notice(
                    message: "The design playbook could not be read again (\(error.description)), so this window keeps "
                        + "the one it has.")
            case nil:
                notice = Notice(message: "No design playbook was found, so this window keeps the one it has.")
            }
        }

        private func adoptPlaybook(_ next: Playbook) async {
            func byID(_ profiles: [DesignProfile]) -> [String: DesignProfile] {
                Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            }
            let profiles = StudioModel.profiles(in: next)
            let (old, new) = (byID(StudioModel.profiles(in: playbook)), byID(profiles))
            let changed = Set(old.keys).union(new.keys).filter { old[$0] != new[$0] }
            playbook = next
            if showsStyleGallery { prepareGallery() }
            guard !changed.isEmpty else { return }
            recheckPiecePicker(profilesChanged: changed)
            recheckSuggestions(profilesChanged: changed)
            recheckProducts(profilesChanged: changed)

            // Each session takes the profiles as a commit does, behind the edits queued before it, so none is lost.
            for key in sessions.keys.sorted() {
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                await commit(to: CommitTarget(room: parts[0], variant: parts[1]), source: .playbook) { session in
                    session.adoptProfiles(profiles)
                    return nil
                }
            }
            if let id = activeStyleID, changed.contains(id),
                isImproving || improvementProposal != nil || repairProposal != nil
            {
                cancelImprovement()
                dismissImprovement()
                dismissRepair()
                notice = Notice(
                    message: "Your taste targets changed, so the change proposed for this layout was dropped.")
            }

            // The strip's layouts with no session are read and judged again. A reading under way began with the
            // playbook before this one, so it ends first.
            await waitForVariants()
            if variants.contains(where: { $0.profileID.map(changed.contains) == true }) {
                refreshThumbnails()
                await waitForVariants()
            }
            await rebuildComparison()
        }

        // MARK: Products and pieces

        /// A suggested product dismissed or shown again: its kind, its maker and the profiles it was judged typical of.
        func recordDismissal(_ event: TasteEvent) {
            writeTaste { try $0.append(event) }
        }

        /// What `recordDismissal(_:)` records once the choice is written, in the room open as it was chosen.
        func dismissalEvent(of candidate: SuggestionCandidate, shownAgain: Bool = false) -> TasteEvent? {
            guard let kind = candidate.product.kind else { return nil }
            let typical = (candidate.judgment?.verdicts ?? [:]).filter { $0.value == .typical }.keys.sorted()
            let product = TasteEvent.Product(kind: kind, maker: candidate.product.maker, typicalOf: typical)
            return tastePlace(room: openRoom?.slug ?? "", type: openRoom?.room.room.roomType ?? .unspecified)
                .event(shownAgain ? .suggestionShownAgain(product) : .suggestionDismissed(product))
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
