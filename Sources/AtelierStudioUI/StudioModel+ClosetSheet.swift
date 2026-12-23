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
            /// The door Add starts behind.
            var openingID: String?
            /// The wall a new door starts on.
            var wallID: String?
            /// What the fields describe now, drawn dashed over the plan; the sheet sets both as they change.
            var preview: Closet?
            var previewDoor: NewClosetDoor?
        }

        /// Whether a closet may be added or changed: on the terms of the room's other answers, or in the import mode
        /// while a house room's checklist shows, and with nothing writing the house.
        var canEditClosets: Bool {
            !isWritingHouse && (mode == .importing ? annotation != nil : canChangeRoomType)
        }

        /// Opens the sheet to add a closet: behind `openingID`, or behind a new door on `wallID`. With neither, behind
        /// the room's first closet door that leads nowhere yet, else behind a new door on a wall with room for it.
        func openClosetSheet(adding openingID: String? = nil, onWall wallID: String? = nil) {
            guard let (slug, room) = closetSheetRoom else { return }
            var openingID = openingID
            if openingID == nil && wallID == nil {
                openingID = ClosetForm.freeDoors(in: room).first { $0.kind == .closetDoor }?.id
            }
            closetSheet = ClosetSheetState(id: UUID(), slug: slug, room: room, openingID: openingID, wallID: wallID)
        }

        /// Opens the sheet to change the closet `closetID`; nothing when the room has no such closet.
        func openClosetSheet(changing closetID: String) {
            guard let (slug, room) = closetSheetRoom, room.closet(closetID) != nil else { return }
            closetSheet = ClosetSheetState(id: UUID(), slug: slug, room: room, closetID: closetID)
        }

        /// The room a closet sheet would open over: the checklist's in the import mode, else the open one; `nil` while no
        /// sheet may open.
        private var closetSheetRoom: (slug: String, room: Room)? {
            guard canEditClosets, !isPresentingSheet else { return nil }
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

        /// Writes a closet answer to the sheet's room. True when written; false with `notice` saying why.
        ///
        /// After every commit queued before it, the room is read from disk off the main actor. When it is no longer the
        /// room the sheet opened over, nothing is written and the room read is taken; the sheet then goes on over it,
        /// unless the closet it changes is itself another. A change that would leave an item in no closet is refused
        /// before the store is asked, in words (decision 1314). A refusal leaves the sheet open.
        func saveCloset(_ answer: RoomAnswer) async -> Bool {
            guard canEditClosets, !isAnswering, let state = closetSheet else { return false }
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
                notice = Notice(message: error.description)
                return false
            }
            let entry = HistoryEntry(
                timestamp: Date(), variant: activeVariant(ofRoom: slug, store: store), roomAnswer: answer, actor: .user)
            let expected = state.room
            let result = await Task.detached(priority: .userInitiated) {
                StudioModel.writeCloset(answer, expecting: expected, recording: entry, in: store)
            }.value
            switch result {
            case .written(let prepared):
                notice = nil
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
                await takeClosetRoom(prepared, slug: slug)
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
                notice = Notice(message: ClosetText.changedElsewhere)
                return false
            case .refused(let message):
                notice = Notice(message: message)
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
            case written(PreparedRoom)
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
                let layouts = try store.manifest().variants.compactMap { info in
                    (try? store.layout(variant: info.name)).map { (name: info.name, layout: $0) }
                }
                if let stranded = ClosetForm.stranded(from: stored, to: answered, layouts: layouts) {
                    return .refused(ClosetText.strands(variant: stranded.variant, count: stranded.itemIDs.count))
                }
                try store.replaceRoom(with: answered, expecting: stored, recording: entry)
                return .written(try preparedRoom(in: store))
            } catch .roomChanged {
                return .changedElsewhere(try? preparedRoom(in: store))
            } catch .layoutInvalidated(let variant, _) {
                return .refused(ClosetText.layoutNoLongerFits(variant))
            } catch {
                return .refused(error.description)
            }
        }
    }
#endif
