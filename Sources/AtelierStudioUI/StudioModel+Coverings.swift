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

        var target: Target
        var openingID: String
        /// The coverings the sheet opened over, the room's or the layout's: Save refuses when they changed meanwhile.
        var start: [OpeningCovering]?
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
            let expectedStart = Self.nonEmptyCoverings(start)
            await writeRoomCoveringAnswer(
                { stored in
                    .coverings(Self.orderedCoverings(coverings, openings: stored.openings))
                },
                expectingUnchangedStart: { stored in
                    stored.coverings == expectedStart
                })
        }

        /// Records whether `openingID` (a door or closet door) has glass a covering can go on, via `RoomAnswer.glazed`.
        /// Not on the undo stack. Refused when `glazed` is `false` and the door already holds a covering, or when a
        /// layout proposes one for it.
        func setGlazed(openingID: String, _ glazed: Bool) async {
            await writeRoomCoveringAnswer(
                { _ in .glazed(openingID: openingID, glazed: glazed) },
                expectingUnchangedStart: nil)
        }

        /// Gives the active layout the proposal `coverings` (`nil` or empty for none) as one undoable step,
        /// `"Proposed Coverings"`. The commit's outcome is `nil`, because no rule reads a covering, so the inspector
        /// keeps the last layout edit's change. Nothing when the layout already proposes it. `start` is the proposal
        /// the change was made over: when the layout holds another by the change's turn, nothing is changed and the
        /// notice says so (decision 888).
        func setProposedCoverings(_ coverings: [OpeningCovering]?, replacing start: [OpeningCovering]?) async {
            guard canChangeRoomType else { return }
            await waitForQueuedCommits()
            guard canChangeRoomType, let current = session else { return }
            let expected = Self.nonEmptyCoverings(start)
            guard current.layout.proposedCoverings == expected else {
                notice = Notice(message: StudioModel.coveringsChangedElsewhere)
                return
            }
            let wanted = Self.orderedCoverings(coverings, openings: current.room.room.openings)
            await commit { session throws(EditSessionError) in
                guard session.layout.proposedCoverings != wanted else { return nil }
                _ = try session.apply(.setCoverings(wanted))
                return nil
            }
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
        static let coveringsChangedElsewhere =
            "\(updatedFromAnotherMac) The coverings changed there while you were choosing, so yours were not saved."

        private func writeRoomCoveringAnswer(
            _ makeAnswer: @escaping @Sendable (Room) -> RoomAnswer,
            expectingUnchangedStart checkStart: (@Sendable (Room) -> Bool)?
        ) async {
            guard canChangeRoomType, !isWritingHouse, !isWritingCoverings,
                let slug = selectedRoom, let store = openRoom?.store
            else { return }
            isWritingCoverings = true
            defer { isWritingCoverings = false }
            await waitForQueuedCommits()
            guard openRoom?.slug == slug else { return }
            let variant = activeVariant ?? "main"
            let result = await Task.detached(priority: .userInitiated) { () -> FinishWrite in
                do throws(ProjectStoreError) {
                    let stored = try store.room()
                    if let checkStart, !checkStart(stored) {
                        return .changedElsewhere(try StudioModel.preparedRoom(in: store))
                    }
                    let answer = makeAnswer(stored)
                    let entry = HistoryEntry(
                        timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user)
                    let answered: Room
                    do {
                        answered = try stored.answering(answer)
                    } catch {
                        return .refused(String(describing: error))
                    }
                    guard answered != stored else { return .unchanged }
                    try store.replaceRoom(with: answered, expecting: stored, recording: entry)
                    return .written(try StudioModel.preparedRoom(in: store))
                } catch .roomChanged {
                    return .changedElsewhere(try? StudioModel.preparedRoom(in: store))
                } catch {
                    return .refused(error.description)
                }
            }.value
            switch result {
            case .written(let prepared):
                await roomChanged(to: prepared, slug: slug)
            case .unchanged:
                break
            case .changedElsewhere(let prepared):
                if let prepared { await roomChanged(to: prepared, slug: slug) }
                let message =
                    checkStart != nil
                    ? StudioModel.coveringsChangedElsewhere
                    : ProjectStoreError.roomChanged.description
                notice = Notice(message: message)
            case .refused(let message):
                notice = Notice(message: message)
            }
        }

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
