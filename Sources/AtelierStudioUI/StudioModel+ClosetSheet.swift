#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The closet sheet's state, and the one path by which it writes (decision 1440): Add a Closet… and Change… over the
    /// open room, or over the checklist's room in the import mode. A closet is an answer about the room, which no undo
    /// step holds.
    extension StudioModel {
        struct ClosetSheetState: Identifiable, Equatable {
            let id: UUID
            var slug: String
            /// The room the sheet opened over; a save expects the store to hold it still.
            var room: Room
            /// The closet being changed; `nil` while adding.
            var closetID: String?
            /// How many items stand in it, over all the room's layouts, as the sheet opened: with any it stays.
            var heldItems = 0
            /// The door Add starts behind.
            var openingID: String?
            /// The wall a new door starts on.
            var wallID: String?
            /// What the fields describe now, drawn dashed over the plan; the sheet sets both as they change.
            var preview: Closet?
            var previewDoor: NewClosetDoor?
            /// Why the last save was refused, until a field changes: the window's notice is behind the sheet.
            var refusal: String?
        }

        /// Whether a closet may be added or changed: on the terms of the room's other answers, or in the import mode
        /// while a house room's checklist shows, and with nothing writing the house.
        var canEditClosets: Bool {
            !isWritingHouse && (mode == .importing ? annotation != nil : canChangeRoomType)
        }

        /// Opens the sheet to add a closet: behind `openingID`, or behind a new door on `wallID`. With neither, behind
        /// the room's first closet door that leads nowhere yet, else behind a new door on a wall with room for it.
        func openClosetSheet(adding openingID: String? = nil, onWall wallID: String? = nil) {
            guard let (slug, room) = roomForClosetSheet() else { return }
            var openingID = openingID
            if openingID == nil && wallID == nil {
                openingID = ClosetForm.freeDoors(in: room).first { $0.kind == .closetDoor }?.id
            }
            closetSheet = ClosetSheetState(id: UUID(), slug: slug, room: room, openingID: openingID, wallID: wallID)
        }

        /// Opens the sheet to change the closet `closetID` of the room `slug`; nothing when the sheet would open over
        /// another room, whose closet of that ID is not the one meant, or when the room has no such closet.
        func openClosetSheet(changing closetID: String, ofRoom slug: String) {
            guard let (open, room) = roomForClosetSheet(), open == slug, room.closet(closetID) != nil else { return }
            closetSheet = ClosetSheetState(
                id: UUID(), slug: slug, room: room, closetID: closetID,
                heldItems: closetItems(ofRoom: slug, in: room)[closetID] ?? 0)
        }

        /// The room a closet sheet opens over: the checklist's in the import mode, else the open one; `nil` while no
        /// sheet may open. While an edit is still being saved the notice says so, since a queued change of the room's
        /// type would make the sheet's room an old one.
        private func roomForClosetSheet() -> (slug: String, room: Room)? {
            guard canEditClosets, !isPresentingSheet else { return nil }
            guard queuedCommitCount == 0, pendingReleases.isEmpty else {
                notice = Notice(message: ClosetText.editBeingSaved)
                return nil
            }
            if mode == .importing { return annotation.map { ($0.slug, $0.room) } }
            guard let slug = selectedRoom, let room = session?.room.room else { return nil }
            return (slug, room)
        }

        func closeClosetSheet() {
            closetSheet = nil
        }

        /// Draws what `form` describes over the plan, dashed, in place of what it described before.
        func previewCloset(_ form: ClosetForm) {
            guard let room = closetSheet?.room else { return }
            closetSheet?.preview = form.closet(in: room)
            closetSheet?.previewDoor = form.newDoor(in: room)
        }

        /// Says why the sheet `id`'s save was refused, in the window's notice and in the sheet while it is still up.
        private func refuseCloset(_ message: String, sheet id: UUID) {
            notice = Notice(message: message)
            if closetSheet?.id == id { closetSheet?.refusal = message }
        }

        /// Writes a closet answer to the sheet's room. True when written, or when there was nothing to write; false with
        /// `notice` and the sheet's `refusal` saying why, or with neither when the sheet may not save now or is gone.
        ///
        /// After every commit queued before it, the room is read from disk off the main actor. When it is no longer the
        /// room the sheet opened over, nothing is written and the room read is taken; the sheet then goes on over it,
        /// unless the closet it changes is itself another. A change that would leave an item in no closet is refused
        /// before the store is asked, in words (decision 1314). A refusal leaves the sheet open. A closet written without
        /// its history line is saved, and the notice says so.
        @discardableResult
        func saveCloset(_ answer: RoomAnswer) async -> Bool {
            guard canEditClosets, !isAnswering, let state = closetSheet else { return false }
            closetSheet?.refusal = nil
            isAnswering = true
            defer { isAnswering = false }
            await waitForQueuedCommits()
            // The sheet may have been closed, or its room left, meanwhile.
            guard closetSheet?.id == state.id else { return false }
            let slug = state.slug
            let store: ProjectStore
            do {
                store = try house.store(forRoom: slug)
            } catch {
                refuseCloset(ClosetText.cannotReachRoom, sheet: state.id)
                return false
            }
            let entry = HistoryEntry(
                timestamp: Date(), variant: activeVariant(ofRoom: slug, store: store), roomAnswer: answer, actor: .user)
            let expected = state.room
            let result = await Task.detached(priority: .userInitiated) {
                StudioModel.writeCloset(answer, expecting: expected, recording: entry, in: store)
            }.value
            switch result {
            case .written(let prepared, let note):
                notice = note.map { Notice(message: $0) }
                if case .setCloset(let closet) = answer {
                    let ceiling = UnconfirmedValue.closetCeiling(closetID: closet.id)
                    if ImportLibrary.answer(answer, settles: ceiling, in: expected) {
                        do {
                            try importLibrary.confirm(ceiling, forRoom: slug)
                        } catch {
                            notice = Notice(message: error.description)
                        }
                        reloadImports()
                    }
                }
                // As the FILL IN list's Remove does: the next closet to take the ID must not find this one's attachment
                // (decision 1322).
                if case .removeCloset(let closetID) = answer {
                    do {
                        try importLibrary.detach([closetID], fromRoom: slug)
                    } catch {
                        notice = Notice(message: error.description)
                    }
                    reloadImports()
                }
                await takeClosetRoom(prepared, slug: slug)
                if closetSheet?.id == state.id { closeClosetSheet() }
                return true
            case .unchanged:
                notice = nil
                if closetSheet?.id == state.id { closeClosetSheet() }
                return true
            case .changedElsewhere(let prepared):
                if let prepared {
                    await takeClosetRoom(prepared, slug: slug)
                    if closetSheet?.id == state.id {
                        let room = prepared.room
                        if let closetID = state.closetID, room.closet(closetID) != expected.closet(closetID) {
                            closeClosetSheet()
                        } else {
                            closetSheet?.room = room
                        }
                    }
                }
                refuseCloset(ClosetText.changedElsewhere, sheet: state.id)
                return false
            case .refused(let message):
                refuseCloset(message, sheet: state.id)
                return false
            }
        }

        /// Every open layout of the room `slug` takes `room`, and its checklist when that shows.
        private func takeClosetRoom(_ room: PreparedRoom, slug: String) async {
            await roomChanged(to: room, slug: slug)
            if mode == .importing, let state = annotation, state.slug == slug {
                refreshAnnotation(slug: slug, keeping: state.selectedRow)
            }
        }

        /// What a closet answer's write came to.
        private enum ClosetWrite: Sendable {
            /// With a note for the person, when its history line may be missing.
            case written(PreparedRoom, note: String?)
            case unchanged
            case changedElsewhere(PreparedRoom?)
            case refused(String)
        }

        nonisolated private static func writeCloset(
            _ answer: RoomAnswer, expecting expected: Room, recording entry: HistoryEntry, in store: ProjectStore
        ) -> ClosetWrite {
            do throws(ProjectStoreError) {
                let stored = try store.room()
                guard stored == expected else { return .changedElsewhere(try preparedRoom(in: store)) }
                let reserved = try store.closetIDsNamedByIgnores()
                let answered: Room
                do {
                    answered = try stored.answering(answer, reservingClosetIDs: reserved)
                } catch {
                    return .refused(ClosetText.refusal(error))
                }
                if changesNothing(answer, from: stored, to: answered) { return .unchanged }
                let layouts = try store.manifest().variants.compactMap { info in
                    (try? store.layout(variant: info.name)).map { (name: info.name, layout: $0) }
                }
                if let stranded = ClosetForm.stranded(from: stored, to: answered, layouts: layouts) {
                    return .refused(
                        ClosetText.strands(
                            variant: store.displayName(ofVariant: stranded.variant), count: stranded.itemIDs.count))
                }
                try store.replaceRoom(with: answered, expecting: stored, recording: entry)
                return .written(try preparedRoom(in: store), note: nil)
            } catch .roomChanged {
                return .changedElsewhere(try? preparedRoom(in: store))
            } catch .layoutInvalidated(let variant, _) {
                return .refused(ClosetText.layoutNoLongerFits(store.displayName(ofVariant: variant)))
            } catch .unconfirmedSave {
                // The room was written, and only its history was not.
                guard let prepared = try? preparedRoom(in: store) else {
                    return .refused(ClosetText.savedWithoutHistory)
                }
                return .written(prepared, note: ClosetText.savedWithoutHistory)
            } catch {
                // The store's words name a file, or a path in it with meters.
                return .refused(ClosetText.cannotReachRoom)
            }
        }

        /// Whether `answer` sets a closet as `stored` holds it already: a `setCloset` marks its closet `annotated`, which
        /// alone is no change to save.
        nonisolated private static func changesNothing(
            _ answer: RoomAnswer, from stored: Room, to answered: Room
        ) -> Bool {
            guard case .setCloset(let closet) = answer,
                let index = answered.closets?.firstIndex(where: { $0.id == closet.id })
            else { return false }
            var unmarked = answered
            unmarked.closets?[index].origin = stored.closet(closet.id)?.origin
            return unmarked == stored
        }
    }
#endif
