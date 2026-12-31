#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The covering sheet's target while it is up (decision 888): the room's coverings or the layout's proposal,
    /// which opening is being edited, and the coverings list it opened over.
    struct CoveringSheetState: Equatable {
        enum Target: Equatable {
            case room
            case layout
        }

        /// The sheet's own, new for each one opened.
        let id = UUID()
        var target: Target
        var openingID: String
        /// The coverings the sheet opened over, the room's or the layout's, or was last moved over (`takeFresh`): Save
        /// writes nothing when they changed meanwhile.
        var start: [OpeningCovering]?
        /// The opening's fields as they stand; `nil` for no covering (decision 1848).
        var form: LayeredCoveringForm?
        /// Whether a Save's write is under way: the sheet stays up, with its fields and buttons off (decision 1848).
        var isSaving = false
        /// Whether a product's swatch is being stored: the fields and Save are off (decision 2132).
        var isTaking = false
        /// The catalog open in the fields' place.
        var browsing: CoveringBrowsing?
        /// Why the last Save was not written, until the next one.
        var refusal: String?

        init(target: Target, openingID: String, start: [OpeningCovering]?) {
            self.target = target
            self.openingID = openingID
            self.start = start
            form = Self.form(for: openingID, in: start)
        }

        private static func form(for openingID: String, in coverings: [OpeningCovering]?) -> LayeredCoveringForm? {
            coverings?.first { $0.openingID == openingID }.map {
                LayeredCoveringForm(covering: $0.covering, over: $0.over)
            }
        }

        /// Moves the sheet over `room` and `coverings`, those another writer left there: the opening's fields stay when
        /// the owner changed them, else show the fresh covering, and every other opening's covering is the fresh one
        /// (decision 1849). Says what the next Save replaces; `words` when no covering changed.
        mutating func takeFresh(_ room: Room, coverings: [OpeningCovering]?, words: String) {
            let before = start?.first { $0.openingID == openingID }
            let now = coverings?.first { $0.openingID == openingID }
            let changed = (coverings ?? []) != (start ?? [])
            let typed = form.map { form in
                (try? form.layers().get()).map { layers in
                    OpeningCovering(openingID: openingID, covering: layers.covering, over: layers.over)
                }
            }
            // `typed` is `.some(nil)` for fields that make no covering yet, which are the owner's all the same.
            let isTheirs = typed.map { $0 != nil && $0 == now } ?? (now == nil)
            let keeps = form != Self.form(for: openingID, in: start) && !isTheirs
            if !keeps { form = Self.form(for: openingID, in: coverings) }
            start = coverings
            if let opening = room.opening(openingID), !opening.canTakeCovering {
                refusal =
                    "\(StudioModel.updatedFromAnotherMac) \(KeptSheetText.openingTakesNoCovering(openingID))"
            } else {
                refusal =
                    changed
                    ? "\(StudioModel.updatedFromAnotherMac) "
                        + KeptSheetText.covering(openingID, keepsYours: keeps, replaces: before != now) : words
            }
        }
    }

    /// Window coverings and glazed doors (decision 888). The room's coverings and door glass change through the answer
    /// path, saved to `room.json` with an answer's history line and kept off ⌘Z; a layout's proposal changes as an
    /// undoable edit, `"Proposed Coverings"`.
    extension StudioModel {
        /// Whether a covering's Change… button may open the sheet: on the room type's terms, with no other sheet up
        /// and nothing writing the house.
        var canChangeCoverings: Bool {
            canChangeRoomType && !isPresentingSheet && !isWritingHouse && coveringSheet == nil && !isWritingCoverings
        }

        /// The open room's coverings, as the active session holds the room.
        var roomCoverings: [OpeningCovering]? { session?.room.room.coverings }

        /// The active layout's proposed coverings.
        var proposedCoverings: [OpeningCovering]? { session?.layout.proposedCoverings }

        func openCoveringSheet(_ target: CoveringSheetState.Target, openingID: String) {
            guard canChangeCoverings else { return }
            coveringSheet = CoveringSheetState(
                target: target,
                openingID: openingID,
                start: target == .room ? roomCoverings : proposedCoverings)
            refreshCoveringCatalogs()
        }

        func closeCoveringSheet() {
            coveringSheet = nil
        }

        /// Reads the owner's covering catalogs off the main actor into `coveringCatalogScan`.
        func refreshCoveringCatalogs() {
            coveringCatalogTask?.cancel()
            guard let source = coveringCatalogSource else {
                coveringCatalogScan = CoveringCatalogScan(catalogs: [], problems: [])
                coveringCatalogTask = nil
                return
            }
            coveringCatalogTask = Task { [weak self] in
                let scan = await Task.detached(priority: .userInitiated) {
                    source.scan()
                }.value
                guard let self, !Task.isCancelled else { return }
                self.coveringCatalogScan = scan
                self.coveringSwatches.forget()
            }
        }

        /// Waits until any pending read of `coveringCatalogSource` finishes; for `--screenshot` and tests.
        func waitForCoveringCatalogs() async {
            while let task = coveringCatalogTask {
                await task.value
                if coveringCatalogTask == task { break }
            }
        }

        /// Gives the open room the coverings `coverings` (`nil` or empty for none) in place of `start`, the coverings
        /// the change was made over: after every commit queued before it, the room is read from disk off the main
        /// actor, and when its coverings are no longer `start`, another Mac changed them, so nothing is written, the
        /// room read is taken and the notice says so (decision 888). Otherwise `RoomAnswer.coverings` is applied and
        /// written through `ProjectStore.replaceRoom`. Not on the undo stack.
        func setRoomCoverings(_ coverings: [OpeningCovering]?, replacing start: [OpeningCovering]?) async {
            let save = await attemptRoomCoverings(coverings, replacing: start)
            if let words = save.noticeWords { notice = Notice(message: words) }
        }

        /// `setRoomCoverings`, giving what it came to and leaving the notice alone. `openingID` is the opening a sheet
        /// is about: when the room on disk no longer has it, or it can take no covering, nothing is written.
        func attemptRoomCoverings(
            _ coverings: [OpeningCovering]?, replacing start: [OpeningCovering]?, for openingID: String? = nil
        ) async -> HouseSave {
            let expected = Self.nonEmptyCoverings(start)
            return await attemptRoomAnswer(
                isWriting: \.isWritingCoverings, whenRoomChanged: StudioModel.roomChangedUnderCovering,
                whenUnreadable: StudioModel.roomUnreadableUnderCovering,
                whenInvalid: KeptSheetText.coveringDoesNotFit
            ) { stored in
                if let openingID, stored.opening(openingID)?.canTakeCovering != true {
                    return .overtaken(notice: StudioModel.coveringsChangedElsewhere)
                }
                return stored.coverings == expected
                    ? .answer(.coverings(Self.orderedCoverings(coverings, openings: stored.openings)))
                    : .overtaken(notice: StudioModel.coveringsChangedElsewhere)
            }
        }

        /// Records whether `openingID` (a door or closet door) has glass a covering can go on, via `RoomAnswer.glazed`.
        /// Not on the undo stack. Refused when `glazed` is `false` and the door already holds a covering, or when a
        /// layout proposes one for it.
        func setGlazed(openingID: String, _ glazed: Bool) async {
            let save = await attemptRoomAnswer(
                isWriting: \.isWritingCoverings, whenRoomChanged: ProjectStoreError.roomChanged.description,
                whenUnreadable: ProjectStoreError.roomChanged.description,
                whenInvalid: KeptSheetText.coveringDoesNotFit
            ) { _ in .answer(.glazed(openingID: openingID, glazed: glazed)) }
            if let words = save.noticeWords { notice = Notice(message: words) }
        }

        /// Gives the active layout the proposal `coverings` (`nil` or empty for none) as one undoable step,
        /// `"Proposed Coverings"`. The commit's outcome is `nil`, because no rule reads a covering, so the inspector
        /// keeps the last layout edit's change. Nothing when the layout already proposes it. `start` is the proposal
        /// the change was made over: when the layout holds another by the change's turn, nothing is changed and the
        /// notice says so (decision 888).
        func setProposedCoverings(_ coverings: [OpeningCovering]?, replacing start: [OpeningCovering]?) async {
            let save = await attemptProposedCoverings(coverings, replacing: start, rereading: false)
            if let words = save.noticeWords { notice = Notice(message: words) }
        }

        /// `setProposedCoverings`, giving what it came to; `rereading` is `attemptProposal`'s.
        func attemptProposedCoverings(
            _ coverings: [OpeningCovering]?, replacing start: [OpeningCovering]?, rereading: Bool
        ) async -> HouseSave {
            let expected = Self.nonEmptyCoverings(start)
            return await attemptProposal(
                changedElsewhere: StudioModel.coveringsChangedElsewhere,
                whenInvalid: KeptSheetText.coveringDoesNotFit, rereading: rereading,
                isCurrent: { $0.proposedCoverings == expected },
                operation: { session in
                    let wanted = Self.orderedCoverings(coverings, openings: session.room.room.openings)
                    return session.layout.proposedCoverings == wanted ? nil : .setCoverings(wanted)
                })
        }

        /// Gives the room and the active layout `script`'s coverings, as `--coverings` asks at launch (decision 888):
        /// the room's as an answer, then the layout's as an edit.
        func applyCoveringScript(_ script: StudioLaunchOptions.CoveringScript) async {
            if script.room != roomCoverings {
                await setRoomCoverings(script.room, replacing: roomCoverings)
            }
            await setProposedCoverings(script.layout, replacing: proposedCoverings)
        }

        /// The words shown when coverings changed on another Mac while the sheet was up, so the change was not saved.
        nonisolated static let coveringsChangedElsewhere =
            "\(updatedFromAnotherMac) The coverings changed there while you were choosing, so yours were not saved."

        /// The room changed between a save's reading and its writing, in none of its coverings.
        nonisolated static let roomChangedUnderCovering =
            "The room changed elsewhere and was read again, so your covering was not saved. Look it over and save again."

        /// The same when the changed room cannot be read.
        nonisolated static let roomUnreadableUnderCovering =
            "The room changed elsewhere and cannot be read now, so your covering was not saved."

        private nonisolated static func nonEmptyCoverings(_ coverings: [OpeningCovering]?) -> [OpeningCovering]? {
            guard let coverings, !coverings.isEmpty else { return nil }
            return coverings
        }

        /// Orders valid opening IDs in `openings` order while preserving unknown IDs at the end so validation still
        /// catches and refuses them.
        private nonisolated static func orderedCoverings(
            _ coverings: [OpeningCovering]?, openings: [Opening]
        ) -> [OpeningCovering]? {
            guard let coverings, !coverings.isEmpty else { return nil }
            let order = Dictionary(
                openings.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
            return coverings.sorted {
                (order[$0.openingID] ?? .max) < (order[$1.openingID] ?? .max)
            }
        }
    }
#endif
