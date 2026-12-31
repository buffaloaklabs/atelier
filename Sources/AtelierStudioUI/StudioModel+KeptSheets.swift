#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Synchronization

    /// The finish sheet's and the covering sheet's saves (decisions 1848 to 1851). The sheet stays up while its write runs,
    /// its fields and buttons off, and closes only once the write has succeeded; otherwise it says why, with what was typed
    /// and Save on again. A room or proposal changed by another writer is taken, and the sheet goes on over it.
    extension StudioModel {
        /// What a save of a finish or a covering came to.
        enum HouseSave: Sendable, Equatable {
            /// Written, or there was nothing to write, with a note for the person when there is one.
            case saved(note: String? = nil)
            /// Another writer changed what the save was made over: nothing was written and the fresh room or proposal is
            /// the window's now.
            case overtaken(String)
            /// Nothing was written, for the reason given.
            case refused(String)
            /// Nothing was tried: something else is being written, or the room was left.
            case notStarted(String)

            /// What a caller with no sheet up says in the window's notice; a save not tried says nothing there.
            var noticeWords: String? {
                switch self {
                case .saved(let note): note
                case .overtaken(let words), .refused(let words): words
                case .notStarted: nil
                }
            }
        }

        // MARK: The room

        /// Writes the answer `step` gives for the room on disk, after every commit queued before it and off the main actor,
        /// with a line naming the active variant; every open layout of the room takes the room written, or the one read
        /// when another writer had changed it. That room is given to `step` once more, for its words; `whenRoomChanged`
        /// when it has none. `isWriting` is on meanwhile.
        func attemptRoomAnswer(
            isWriting: ReferenceWritableKeyPath<StudioModel, Bool>, whenRoomChanged: String, whenUnreadable: String,
            whenInvalid: String, _ step: @escaping @Sendable (Room) -> FinishStep
        ) async -> HouseSave {
            guard canChangeRoomType, !isWritingHouse, let slug = selectedRoom, let store = openRoom?.store else {
                return .notStarted(KeptSheetText.busy)
            }
            self[keyPath: isWriting] = true
            defer { self[keyPath: isWriting] = false }
            await waitForQueuedCommits()
            guard openRoom?.slug == slug else { return .notStarted(KeptSheetText.left) }
            let variant = activeVariant ?? "main"
            let result = await Task.detached(priority: .userInitiated) {
                StudioModel.writeRoomAnswer(step, variant: variant, whenInvalid: whenInvalid, in: store)
            }.value
            switch result {
            case .written(let prepared, let note):
                await roomChanged(to: prepared, slug: slug)
                return .saved(note: note)
            case .unchanged:
                return .saved()
            case .changedElsewhere(let prepared):
                guard let prepared else { return .refused(whenUnreadable) }
                await roomChanged(to: prepared, slug: slug)
                // The room can have changed in something else than what is being saved.
                if case .overtaken(let said) = step(prepared.room) { return .overtaken(said) }
                return .overtaken(whenRoomChanged)
            case .refused(let message):
                return .refused(message)
            }
        }

        /// What a room answer's write came to.
        private enum RoomWrite: Sendable {
            case written(PreparedRoom, note: String?)
            case unchanged
            case changedElsewhere(PreparedRoom?)
            case refused(String)
        }

        nonisolated private static func writeRoomAnswer(
            _ step: (Room) -> FinishStep, variant: String, whenInvalid: String, in store: ProjectStore
        ) -> RoomWrite {
            do throws(ProjectStoreError) {
                let stored = try store.room()
                let answer: RoomAnswer
                switch step(stored) {
                case .answer(let made): answer = made
                case .unchanged: return .unchanged
                case .overtaken: return .changedElsewhere(try preparedRoom(in: store))
                }
                let answered: Room
                do {
                    answered = try stored.answering(answer)
                } catch {
                    // Validation's own words name a path in the room's file.
                    if case .invalid = error { return .refused(whenInvalid) }
                    return .refused(error.description)
                }
                guard answered != stored else { return .unchanged }
                try store.replaceRoom(
                    with: answered, expecting: stored,
                    recording: HistoryEntry(timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user))
                return .written(try preparedRoom(in: store), note: nil)
            } catch .roomChanged {
                return .changedElsewhere(try? preparedRoom(in: store))
            } catch .layoutInvalidated(let variant, _) {
                return .refused(BuiltInText.layoutNoLongerFits(variant))
            } catch .unconfirmedSave {
                // The room was written, and only its history was not.
                guard let prepared = try? preparedRoom(in: store) else {
                    return .refused(BuiltInText.savedWithoutHistory)
                }
                return .written(prepared, note: BuiltInText.savedWithoutHistory)
            } catch {
                return .refused(BuiltInText.cannotReachRoom)
            }
        }

        // MARK: The layout's proposal

        /// What a proposal's commit did, noted from inside the commit.
        private enum ProposalCommit: Sendable {
            case notRun, landed
            case refused(String)
            case failed(EditSessionError)
        }

        /// Commits `operation`, a proposal's change, to the active layout as one undoable step. `isCurrent` says whether
        /// the layout still proposes what the change was made over; `operation` is `nil` when it already proposes what is
        /// wanted. With `rereading`, for a sheet still up, a layout changed on disk is read again and the commit's notice,
        /// which is behind the sheet, is taken back; without it the notice stands and nothing is said twice.
        func attemptProposal(
            changedElsewhere: String, whenInvalid: String, rereading: Bool,
            isCurrent: (AtelierCore.Layout) -> Bool,
            operation: @escaping @Sendable (EditSession) -> EditOperation?
        ) async -> HouseSave {
            guard canChangeRoomType, let target = activeTarget else { return .notStarted(KeptSheetText.busy) }
            await waitForQueuedCommits()
            guard activeTarget == target else { return .notStarted(KeptSheetText.left) }
            guard canChangeRoomType, let current = session else { return .notStarted(KeptSheetText.busy) }
            guard isCurrent(current.layout) else { return .overtaken(changedElsewhere) }
            let before = notice
            let done = Mutex(ProposalCommit.notRun)
            await commit(to: target) { session throws(EditSessionError) in
                guard let operation = operation(session) else {
                    done.withLock { $0 = .landed }
                    return nil
                }
                do throws(EditSessionError) {
                    let outcome = try session.apply(operation)
                    done.withLock {
                        switch outcome {
                        case .applied: $0 = .landed
                        case .refused(let refusal): $0 = .refused(refusal.message)
                        case .invalid: $0 = .refused(whenInvalid)
                        }
                    }
                } catch {
                    done.withLock { $0 = .failed(error) }
                    throw error
                }
                return nil
            }
            switch done.withLock({ $0 }) {
            case .notRun: return .notStarted(KeptSheetText.busy)
            case .landed: return .saved()
            case .refused(let words): return .refused(words)
            case .failed(let error):
                guard rereading, activeTarget == target else { return .notStarted(KeptSheetText.layoutNotSaved) }
                notice = before
                switch error {
                case .store: return .refused(KeptSheetText.layoutNotSaved)
                case .changedOnDisk, .unconfirmedSave:
                    guard rereadActiveVariant() else { return .refused(KeptSheetText.layoutUnreadable) }
                    if case .unconfirmedSave = error { return .saved(note: BuiltInText.savedWithoutHistory) }
                    guard let session, isCurrent(session.layout) else { return .overtaken(changedElsewhere) }
                    return .overtaken(KeptSheetText.layoutChanged)
                }
            }
        }

        /// Reads the active layout again as Open Again does; `false`, with no notice, when it cannot be read.
        private func rereadActiveVariant() -> Bool {
            let before = notice
            defer { notice = before }
            return reloadActiveVariant()
        }

        // MARK: The finish sheet

        /// Closes the finish sheet for the person, by Cancel or Escape: not while it is saving.
        func dismissFinishSheet() {
            guard finishSheet?.isSaving != true else { return }
            closeFinishSheet()
        }

        /// The finish sheet's Save: writes what its forms make, the sheet staying up until that has succeeded; a page sent
        /// from Safari whose tile they hold leaves the waiting list then (decision 1191). Nothing while a form holds a
        /// mistake, an image is being stored for one (decision 1947) or a save runs.
        @discardableResult
        func saveOpenFinishSheet() -> Task<Void, Never>? {
            guard let state = finishSheet, !state.isSaving, !state.isStoringImage, let room = session?.room.room,
                case .success(let surfaces) = FinishSheet.result(of: state, room: room)
            else { return nil }
            guard state.surface == .builtIns else { return saveFinishSheet(surfaces) }
            guard let save = state.builtIn?.save(in: room) else { return nil }
            // At once, so a second press before the save's turn does nothing.
            return Task.immediate { await saveBuiltInFinish(save.finish, scope: save.scope) }
        }

        /// The sheet `id`'s save has ended: it closes when that succeeded, else goes on with why. With the sheet gone
        /// meanwhile, or its layout no longer open, the window's notice says it.
        func landFinishSheet(_ save: HouseSave, sheet id: UUID) {
            let isUp = finishSheet?.id == id
            if case .saved(let note) = save {
                if isUp { closeFinishSheet() }
                if let note { notice = Notice(message: note) }
                return
            }
            guard isUp, let session else {
                if isUp { closeFinishSheet() }
                sayUnsaved(save)
                return
            }
            finishSheet?.isSaving = false
            switch save {
            case .saved: break
            case .refused(let words), .notStarted(let words): finishSheet?.refusal = words
            case .overtaken(let words):
                // Read first: the sheet cannot be read while it is being changed.
                let surfaces = finishSheet?.target == .room ? roomSurfaces : proposedSurfaces
                finishSheet?.takeFresh(session.room.room, surfaces: surfaces, words: words)
            }
        }

        private func sayUnsaved(_ save: HouseSave) {
            switch save {
            case .saved: break
            case .overtaken(let words), .refused(let words), .notStarted(let words):
                notice = Notice(message: words)
            }
        }

        // MARK: The covering sheet

        /// Closes the covering sheet for the person, by Cancel or Escape: not while it is saving.
        func dismissCoveringSheet() {
            guard coveringSheet?.isSaving != true else { return }
            closeCoveringSheet()
        }

        /// The covering sheet's Save, of what its fields make. Nothing while they hold a mistake or a save runs.
        @discardableResult
        func saveOpenCoveringSheet() -> Task<Void, Never>? {
            guard let state = coveringSheet, !state.isSaving, !state.isTaking, let room = session?.room.room else {
                return nil
            }
            var covering: WindowCovering?
            var over: WindowCovering?
            if let form = state.form {
                guard case .success(let layers) = form.layers() else { return nil }
                (covering, over) = (layers.covering, layers.over)
            }
            return saveCoveringSheet(
                CoveringSheet.updatedCoverings(
                    in: state.start, for: state.openingID, to: covering, over: over, room: room))
        }

        /// Writes `coverings`, every opening's with this one's changed, over the coverings the
        /// sheet was opened or last moved over. The sheet closes only when that succeeded. Nothing while a save runs.
        @discardableResult
        func saveCoveringSheet(_ coverings: [OpeningCovering]?) -> Task<Void, Never>? {
            guard let state = coveringSheet, !state.isSaving else { return nil }
            coveringSheet?.isSaving = true
            coveringSheet?.refusal = nil
            return Task {
                let save: HouseSave
                switch state.target {
                case .room: save = await attemptRoomCoverings(coverings, replacing: state.start, for: state.openingID)
                case .layout: save = await attemptProposedCoverings(coverings, replacing: state.start, rereading: true)
                }
                landCoveringSheet(save, sheet: state.id)
            }
        }

        private func landCoveringSheet(_ save: HouseSave, sheet id: UUID) {
            let isUp = coveringSheet?.id == id
            if case .saved(let note) = save {
                if isUp { closeCoveringSheet() }
                if let note { notice = Notice(message: note) }
                return
            }
            guard isUp, let session else {
                if isUp { closeCoveringSheet() }
                sayUnsaved(save)
                return
            }
            coveringSheet?.isSaving = false
            switch save {
            case .saved: break
            case .refused(let words), .notStarted(let words): coveringSheet?.refusal = words
            case .overtaken(let words):
                let coverings = coveringSheet?.target == .room ? roomCoverings : proposedCoverings
                coveringSheet?.takeFresh(session.room.room, coverings: coverings, words: words)
            }
        }
    }
#endif
