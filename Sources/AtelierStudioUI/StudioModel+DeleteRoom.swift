#if os(macOS)
    import AtelierStudio
    import Foundation

    /// What Delete Room…'s confirmation asks about: the room, its name and its words (decision 722).
    struct RoomDeletionRequest: Equatable {
        var slug: String
        var question: String
        var message: String
    }

    /// Deleting a room (decisions 720 to 724): a room's row in HOUSE, or File > Delete Room… for the selected room, asks
    /// first; the room leaves `house.json` and its package goes to the Trash.
    extension StudioModel {
        /// Whether Delete Room… is on for the room `slug`: the house lists it, no deletion is under way, the window is
        /// editing (not Compare All or an import), no sheet or dialog is up, and no item or piece is dragged and Add to
        /// Room is not searching, nor is a piece being deleted. A run or an edit still saving is refused with its
        /// reason when asked (`roomDeletionRefusal`), so the owner learns why (decision 724).
        func canDeleteRoom(_ slug: String) -> Bool {
            rooms.contains { $0.id == slug } && !isDeletingRoom && !isDeletingPiece && mode == .edit
                && !isPresentingSheet && pendingPieceDeletion == nil && !isDragging && draggedPieceID == nil
                && findingRoom == nil
        }

        /// File > Delete Room…'s room: the selected one, when it may be deleted.
        var canDeleteSelectedRoom: Bool {
            selectedRoom.map(canDeleteRoom) ?? false
        }

        /// Why the room `slug` cannot be deleted now, or `nil` (decision 724): a designer or critique run writing to
        /// it, an edit still being saved, or another write to the house under way.
        func roomDeletionRefusal(_ slug: String) -> String? {
            let name = rooms.first { $0.id == slug }?.name ?? slug
            if let run = designRun, run.roomSlug == slug, !run.isFinished {
                let kind = run.kind == .design ? "A designer run" : "A critique"
                return "\(kind) is writing to “\(name)”. Stop it or let it finish, then delete the room."
            }
            if queuedCommitCount > 0 || pendingReleases.contains(where: { $0.key.hasPrefix("\(slug)/") }) {
                return "An edit is still being saved. Delete “\(name)” again in a moment."
            }
            if isWritingHouse {
                return "The house is being written. Delete “\(name)” again in a moment."
            }
            return nil
        }

        /// Asks to delete the room `slug`: its confirmation comes up, naming it and counting its layouts, or the notice
        /// says why it cannot be deleted now.
        func requestRoomDeletion(_ slug: String) {
            guard canDeleteRoom(slug), let entry = rooms.first(where: { $0.id == slug }) else { return }
            if let refusal = roomDeletionRefusal(slug) {
                notice = Notice(message: refusal)
                return
            }
            let count = try? house.store(forRoom: slug).manifest().variants.count
            let fromImport = importLibrary.recordAdding(slug) != nil
            pendingRoomDeletion = RoomDeletionRequest(
                slug: slug, question: RoomDeletionText.question(roomName: entry.name),
                message: RoomDeletionText.message(layoutCount: count, fromImport: fromImport))
        }

        /// File > Delete Room…: asks to delete the selected room.
        func requestSelectedRoomDeletion() {
            if let selectedRoom { requestRoomDeletion(selectedRoom) }
        }

        /// Deletes the room `slug` (decision 720): off the main actor, `house.json` is written without it and its
        /// package goes to the Trash; then the window forgets it, and when it was selected the next room in the list is
        /// (the one before it when it was last), or none (decision 723). Pieces placed in it read as not placed; the
        /// catalog and the imports are the house's, and keep everything. A refusal is the notice.
        func deleteRoom(_ slug: String) async {
            pendingRoomDeletion = nil
            guard canDeleteRoom(slug) else { return }
            if let refusal = roomDeletionRefusal(slug) {
                notice = Notice(message: refusal)
                return
            }
            guard let trash = roomTrash else {
                notice = Notice(message: StudioModel.noTrashMessage)
                return
            }
            let position = rooms.firstIndex { $0.id == slug } ?? 0
            isDeletingRoom = true
            defer { isDeletingRoom = false }
            if selectedRoom == slug { cancelDrag() }
            let house = house
            let library = importLibrary
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String?, HouseError> in
                Result { () throws(HouseError) -> String? in
                    try house.removeRoom(slug, trash: trash)
                    // The import that added it offers it again (decision 725).
                    do throws(ImportLibraryError) {
                        try library.release(slug)
                        return nil
                    } catch {
                        return error.description
                    }
                }
            }.value
            let importProblem: String?
            switch result {
            case .failure(let error):
                reloadRooms()
                notice = Notice(message: error.description)
                return
            case .success(let problem):
                importProblem = problem
            }
            forgetRoom(slug)
            forgetSpokenChanges(ofRoom: slug)
            settleProposals(ofRoom: slug)
            // A room added later may take the slug.
            designBriefs[slug] = nil
            forgetInterview(slug)
            critiqueBriefs[slug] = nil
            reloadRooms()
            reloadImports()
            if selectedRoom == slug { selectRoom(after: position) }
            reloadPieces()
            await forgetProductChoices(room: slug)
            if let importProblem {
                notice = Notice(
                    message: "The room was deleted, but its import could not offer it again: \(importProblem)")
            }
        }

        /// Whether Add Back is on: as for deleting a room, no write to the house is under way and the window is not
        /// busy (decision 726).
        var canAddBackRoom: Bool {
            !isDeletingRoom && !isWritingHouse && mode == .edit && !isPresentingSheet && !isDragging
        }

        /// Reads the house folder again for rooms to add back, as when the app comes to the front (decision 726).
        func refreshUnlistedRooms() {
            unlistedRooms = house.unlistedRooms()
        }

        /// Lists the room `slug`, put back from the Trash, at the end of the house and selects it (decision 726).
        func addBackRoom(_ slug: String) {
            guard canAddBackRoom else { return }
            do {
                try house.addBack(slug)
            } catch {
                notice = Notice(message: error.description)
                reloadRooms()
                return
            }
            reloadRooms()
            selectRoom(slug)
            reloadPieces()
        }

        static let noTrashMessage = "Rooms can't be moved to the Trash here."

        /// Selects the room now at `position`, else the nearest one before it, passing over a room that cannot be
        /// opened; shows no room when none can be (decision 723).
        private func selectRoom(after position: Int) {
            let order =
                Array(rooms[min(position, rooms.count)...]) + Array(rooms[..<min(position, rooms.count)].reversed())
            for entry in order where entry.problem == nil {
                selectRoom(entry.id)
                if selectedRoom == entry.id { return }
            }
            let kept = notice
            clearRoomSelection()
            notice = kept
        }
    }
#endif
