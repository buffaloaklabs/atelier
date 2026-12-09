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
        }

        /// What a piece row's drag carries: `atelier-piece:<id>`, so text from elsewhere dropped on the plan does
        /// nothing.
        static let pieceDragPrefix = "atelier-piece:"

        /// The piece ID a drag's text names, or `nil` for any other text.
        static func pieceID(fromDragText text: String) -> String? {
            guard text.hasPrefix(pieceDragPrefix) else { return nil }
            let id = String(text.dropFirst(pieceDragPrefix.count))
            return Piece.isValidID(id) ? id : nil
        }

        /// Whether a piece may be put into the layout now: a layout is edited (not Compare All or the import mode),
        /// no item is dragged, no repair, improvement or send is shown, and no piece sheet, picker, style gallery or
        /// Add to Room is under way.
        var canPlacePiece: Bool {
            canChangeStyle && pieceSheet == nil && piecePicker == nil && !showsStyleGallery && !isFindingRoom
        }

        /// A drag of `pieceID` began in the sidebar.
        func beginPieceDrag(_ pieceID: String) {
            draggedPieceID = pieceID
            pieceDropHover = nil
            cancelAdding()
        }

        /// The dragged piece is over the plan at `point` (room meters), or has left it (`nil`): works out what a drop
        /// there would do, without running a rule, so it can follow the pointer.
        func pieceHovered(at point: Vec2?) {
            guard let point, canPlacePiece, let pieceID = draggedPieceID,
                let piece = pieces.first(where: { $0.id == pieceID }), let session, let layout = displayedLayout
            else {
                if pieceDropHover != nil { pieceDropHover = nil }
                return
            }
            let hover = PieceDropHover(
                pieceID: pieceID, point: point,
                preview: PiecePlacing.preview(piece, at: point, in: layout, room: session.room))
            if hover != pieceDropHover { pieceDropHover = hover }
        }

        /// Drops `pieceID` at `point` (room meters): on the item of its kind under the point, `setPiece` as the
        /// inspector's Piece row does ("Choose Piece for <id>"); elsewhere a new item of the piece, `place` ("Add
        /// <id>"); either one undoable step, checked by the rules as every edit is, and the item selected. A refusal
        /// (a locked item, outside the room, no table under a lamp) changes nothing and says why.
        func dropPiece(_ pieceID: String, at point: Vec2) async {
            draggedPieceID = nil
            pieceDropHover = nil
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }) else { return }
            // Read the layout as the commits queued before it leave it, so a new item's ID is free when it lands.
            await waitForQueuedCommits()
            guard canPlacePiece, let session else { return }
            switch PiecePlacing.drop(piece, at: point, in: session.layout, room: session.room) {
            case .failure(let refusal):
                notice = Notice(message: refusal.description)
            case .success(.setPiece(let itemID)):
                if case .applied = await apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece))) {
                    selectedItemID = itemID
                }
            case .success(.place(let item)):
                if case .applied = await apply(.place(item: item)) { selectedItemID = item.id }
            }
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Add to Room: a new item of `pieceID` where the solver's pose proposer finds a place that fails no new hard
        /// rule (`PiecePlacing.findRoom`), looked for off the main actor and added as one step ("Add <id>") and
        /// selected; when there is none, or the layout changed during the search, nothing is added and the notice
        /// says so.
        func addPieceToRoom(_ pieceID: String) async {
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }) else { return }
            isFindingRoom = true
            defer { isFindingRoom = false }
            await waitForQueuedCommits()
            guard let session, let target = activeTarget else { return }
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            let search = Task.detached(priority: .userInitiated) {
                PiecePlacing.findRoom(for: piece, in: layout, room: room, profile: profile)
            }
            findRoomTask = Task { _ = await search.value }
            let found = await search.value
            findRoomTask = nil
            switch found {
            case .noRoom(let reason):
                notice = Notice(message: reason)
            case .placed(let item, _):
                guard activeTarget == target, self.session?.layout == layout else {
                    notice = Notice(
                        message: "The layout changed while a place for \(piece.name) was found, so it was not added; "
                            + "choose Add to Room again.")
                    return
                }
                isFindingRoom = false
                if case .applied = await apply(.place(item: item), to: target) { selectedItemID = item.id }
                refreshPlacements(ofRoom: target.room)
            }
        }

        /// Waits until Add to Room's search ends, for tests and screenshots.
        func waitForFindingRoom() async {
            await findRoomTask?.value
        }
    }
#endif
