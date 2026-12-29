#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A catalog piece put into the edited layout from the sidebar (decisions 490 to 494): dragged onto the plan, or
    /// added where the rules find room for it by a piece row's Add to Room.
    extension StudioModel {
        /// What the canvas shows while a piece is dragged over it.
        struct PieceDropHover: Equatable, Sendable {
            var pieceID: String
            /// The room point under the pointer, in meters.
            var point: Vec2
            var preview: PiecePlacing.Preview
            /// That Option would stand the piece on what is under it (decision 2067).
            var hint: String?
        }

        /// Add to Room's search: the piece and the room and layout searched.
        struct FindingRoom: Equatable, Sendable {
            var pieceID: String
            var pieceName: String
            var target: CommitTarget
        }

        /// Whether Add to Room is looking for a place.
        var isFindingRoom: Bool { findingRoom != nil }

        /// The piece ID a drag's data names: the ID as UTF-8, or `nil` for anything that is not one.
        static func pieceID(fromDragData data: Data) -> String? {
            guard let text = String(data: data, encoding: .utf8), Piece.isValidID(text) else { return nil }
            return text
        }

        /// Whether a piece may be put into the layout now: a layout is edited (not Compare All or the import mode),
        /// nothing `sheetBlock` names holds the window (a drag, a repair or improvement under way or shown, a sheet up,
        /// an answer being written), and Add to Room is not under way (decision 497).
        var canPlacePiece: Bool {
            canChangeStyle && sheetBlock(besides: nil) == nil && !isFindingRoom
        }

        /// A drag of `pieceID` began in the sidebar.
        func beginPieceDrag(_ pieceID: String) {
            draggedPieceID = pieceID
            pieceDropHover = nil
            cancelAdding()
        }

        /// A piece's drag ended without a drop of a piece: nothing is dragged any more.
        func endPieceDrag() {
            draggedPieceID = nil
            pieceDropHover = nil
        }

        /// The dragged piece is over the plan at `point` (room meters), or has left it (`nil`): works out what a drop
        /// there would do, without running a rule, so it can follow the pointer. With `standing`, Option held, a drop over
        /// a piece stands a new item on it (decision 1835).
        func pieceHovered(at point: Vec2?, standing: Bool = false) {
            guard let point, canPlacePiece, let pieceID = draggedPieceID,
                let piece = pieces.first(where: { $0.id == pieceID }), let session, let layout = displayedLayout
            else {
                if pieceDropHover != nil { pieceDropHover = nil }
                return
            }
            let preview = PiecePlacing.preview(piece, at: point, standing: standing, in: layout, room: session.room)
            let hint =
                standing
                ? nil : StandingHint.hint(for: piece, doing: preview, at: point, in: layout, room: session.room)
            let hover = PieceDropHover(
                pieceID: pieceID, point: point, preview: preview, hint: hint.map(itemNames.naming))
            if hover != pieceDropHover { pieceDropHover = hover }
        }

        /// Drops `pieceID` at `point` (room meters): on the item of its kind under the point, `setPiece` as the
        /// inspector's Piece row does ("Choose Piece for <id>"); elsewhere a new item of the piece, `place` ("Add
        /// <id>"); either one undoable step, checked by the rules as every edit is, and the item selected. A refusal
        /// (a locked item, outside the room, no table under a lamp) changes nothing and says why. With `standing`, Option
        /// held, a new item stands on the piece under the point, never in another's place (decision 1835).
        func dropPiece(_ pieceID: String, at point: Vec2, standing: Bool = false) async {
            draggedPieceID = nil
            pieceDropHover = nil
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }) else { return }
            // Read the layout as the commits queued before it leave it, so a new item's ID is free when it lands.
            await waitForQueuedCommits()
            guard canPlacePiece, let session else { return }
            if standing,
                let stood = PiecePlacing.standing(piece, at: point, in: session.layout, room: session.room)
            {
                await addStanding(stood, byPointer: true)
                if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
                return
            }
            switch PiecePlacing.drop(piece, at: point, in: session.layout, room: session.room) {
            case .failure(let refusal):
                notice = Notice(message: refusal.description)
            case .success(.setPiece(let itemID)):
                if case .applied = await apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece))) {
                    selectedItemID = itemID
                    focusCanvasAfterAdding(byPointer: true)
                }
            case .success(.place(let item)):
                if case .applied = await apply(.place(item: item)) {
                    selectedItemID = item.id
                    focusCanvasAfterAdding(byPointer: true)
                }
            }
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Add to Room: a new item of `pieceID` where the solver's pose proposer finds a place that fails no new hard
        /// rule (`PiecePlacing.findRoom`), looked for off the main actor while the canvas shows it with Cancel, and added
        /// as one step ("Add <id>") and selected. The result is judged once every commit queued meanwhile has landed:
        /// when the layout changed during the search, nothing is added and the notice says so. Choosing another room
        /// or layout, Compare All or Cancel stops the search, and nothing is said about it (decision 496).
        func addPieceToRoom(_ pieceID: String) async {
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }), let target = activeTarget
            else { return }
            cancelAdding()
            findRoomGeneration += 1
            let generation = findRoomGeneration
            findingRoom = FindingRoom(pieceID: piece.id, pieceName: piece.name, target: target)
            await waitForQueuedCommits()
            guard findRoomGeneration == generation, activeTarget == target, let session else { return }
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            let search = Task.detached(priority: .userInitiated) {
                PiecePlacing.findRoom(
                    for: piece, in: layout, room: room, profile: profile, shouldStop: { Task.isCancelled })
            }
            findRoomTask = search
            let found = await search.value
            if let afterRoomFound { await afterRoomFound() }
            // An edit made during the search may still be landing; the result is judged against the layout after it.
            await waitForQueuedCommits()
            guard findRoomGeneration == generation else { return }
            findRoomTask = nil
            findingRoom = nil
            guard activeTarget == target else { return }
            switch found {
            case .stopped:
                return
            case .noRoom(let reason):
                notice = Notice(message: reason)
            case .placed(let item, _):
                guard self.session?.layout == layout else {
                    notice = Notice(
                        message: "The layout changed while a place for \(piece.name) was found, so it was not added; "
                            + "choose Add to Room again.")
                    return
                }
                if case .applied = await apply(.place(item: item), to: target) {
                    selectedItemID = item.id
                    focusCanvasAfterAdding()
                }
                refreshPlacements(ofRoom: target.room)
            }
        }

        /// Stops Add to Room's search: its result is dropped when it arrives, with no notice.
        func cancelFindingRoom() {
            guard findingRoom != nil || findRoomTask != nil else { return }
            findRoomTask?.cancel()
            findRoomTask = nil
            findRoomGeneration += 1
            findingRoom = nil
        }
    }
#endif
