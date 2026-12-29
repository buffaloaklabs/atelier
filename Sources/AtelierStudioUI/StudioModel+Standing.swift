#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Standing one item on another by hand (decisions 1830 to 1835): the inspector's and the canvas's menu, a piece's Stand
    /// on menu, and Option during a drag.
    extension StudioModel {
        /// What the drag with Option held shows over the plan.
        struct StandingHover: Equatable, Sendable {
            /// The piece the item would stand on; `nil` when it would stand on none, and `message` says why, or that Option
            /// would stand it there (decision 2067).
            var supportID: String?
            var message: String
        }

        /// The choices of one item's Stands on menu.
        struct StandingMenu: Equatable, Sendable {
            var itemID: String
            /// The piece or built-in it rests on, as the rules read it (`Resting.supports`, `Resting.builtIns`).
            var supportID: String?
            /// Whether the menu offers the floor: not for a lamp or a TV.
            var offersFloor: Bool
            var isOnFloor: Bool
            var choices: [Stacking.Choice]
            /// Why the item cannot be stood anywhere: it is locked, or carries a locked one.
            var held: String?
        }

        /// The Stands on menu of `itemID`; `nil` for a rug, a ceiling light, an item on a wall, and one not in the layout.
        /// During a drag it holds no choices, since nothing can be chosen.
        func standingMenu(for itemID: String) -> StandingMenu? {
            guard let session, let layout = displayedLayout, let item = layout.item(itemID), Stacking.canStand(item)
            else { return nil }
            let tolerance = session.room.constants.restingTolerance
            let lockedRider = Resting.riders(of: itemID, in: layout, tolerance: tolerance).first {
                layout.item($0)?.locked == true
            }
            let held =
                item.locked
                ? "\(itemID) is locked. Unlock it to stand it elsewhere."
                : lockedRider.map { "\(itemID) carries the locked \($0). Unlock \($0) first." }
            return StandingMenu(
                itemID: itemID,
                supportID: Resting.supports(of: layout.items, tolerance: tolerance)[itemID]
                    ?? Resting.builtIns(under: layout.items, in: session.room.room, tolerance: tolerance)[itemID],
                offersFloor: !Stacking.needsSupport.contains(item.kind), isOnFloor: item.mount == .floor,
                choices: held == nil && !isDragging
                    ? Stacking.choices(for: itemID, in: layout, room: session.room) : [],
                held: held)
        }

        /// Stands `itemID` on `supportID`, or on the floor with `nil`, as one undoable step, and selects it. A refusal
        /// changes nothing and says why.
        func stand(_ itemID: String, on supportID: String?) async {
            guard !isDragging, session?.layout.item(itemID) != nil else { return }
            if !selection.contains(itemID) { selectedItemID = itemID }
            await applyMeasuringSeats([.stand(itemID: itemID, on: supportID)], named: "Stand \(itemID)")
        }

        /// `apply(_:named:to:)`, in which a seat something is stood on for the first time takes the height its piece's
        /// model shows, when it has one that shows a seat (decision 1878). The model is read where the commit runs, off
        /// the main actor.
        @discardableResult
        func applyMeasuringSeats(_ operations: [EditOperation], named name: String, to target: CommitTarget? = nil)
            async -> EditOutcome?
        {
            let catalog = pieceCatalog
            return await commit(to: target) { session throws(EditSessionError) in
                try session.apply(
                    operations, named: name, measuringSeats: { StudioModel.seat(of: $0, in: catalog) })
            }
        }

        /// The seat the model of `item`'s piece shows; `nil` without a piece, a model or a seat in it.
        nonisolated static func seat(of item: PlacedItem, in catalog: PieceCatalog) -> SeatFinder.Seat? {
            guard let id = item.pieceID, let piece = try? catalog.piece(id),
                case .success(let url) = catalog.modelURL(for: piece)
            else { return nil }
            return PieceModelCheck.seat(modelAt: url, kind: item.kind, size: item.size)
        }

        /// Option pressed or let go during a drag, with the pointer still: the drag is worked out again where it is.
        func setDragStanding(_ standing: Bool) {
            guard let state = drag, state.standing != standing, let pointer = state.pointer else { return }
            drag(to: pointer, standing: standing)
        }

        /// The items a new one of `pieceID` could stand on, for its row's menu; empty when no piece may be placed.
        func standingChoices(forPiece pieceID: String) -> [String] {
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }), let layout = session?.layout
            else { return [] }
            return PiecePlacing.standingChoices(for: piece, in: layout)
        }

        /// The built-ins a new item of `pieceID` could stand on (decision 1843).
        func builtInChoices(forPiece pieceID: String) -> [String] {
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }), let session else { return [] }
            return PiecePlacing.builtInChoices(for: piece, in: session.layout, room: session.room.room)
        }

        /// The outline of the piece or built-in an Option-drag would stand its item on; empty for none.
        var standingOutline: [Vec2] {
            guard let id = standingHover?.supportID, let session, let layout = displayedLayout else { return [] }
            return Stacking.footprint(of: id, in: layout, room: session.room.room)?.corners ?? []
        }

        /// Adds a new item of `pieceID` in the middle of `supportID`, as one step ("Add <id>"), and selects it.
        func standPiece(_ pieceID: String, on supportID: String) async {
            guard canPlacePiece, let piece = pieces.first(where: { $0.id == pieceID }) else { return }
            await waitForQueuedCommits()
            guard canPlacePiece, let session else { return }
            await addStanding(
                PiecePlacing.standing(piece, on: supportID, in: session.layout, room: session.room)
                    .map { (item: $0, supportID: supportID) })
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Adds a made-up cushion on `supportID`, through the same edit as a piece from the sidebar: `--add-cushion`'s.
        func addCushion(on supportID: String) async {
            guard let session else { return }
            let cushion = Piece(
                id: "made-up-cushion", name: "Made-up Cushion", kind: .other,
                size: ItemSize(width: 0.5, depth: 0.2, height: 0.42), status: .considering)
            await addStanding(
                PiecePlacing.standing(cushion, on: supportID, in: session.layout, room: session.room).map { item in
                    var item = item
                    item.pieceID = nil
                    return (item: item, supportID: supportID)
                })
            selectedItemID = supportID
        }

        /// Adds the item, or says why it cannot stand there.
        func addStanding(
            _ stood: Result<(item: PlacedItem, supportID: String), PiecePlacing.Refusal>, byPointer: Bool = false
        ) async {
            switch stood {
            case .failure(let refusal): notice = Notice(message: refusal.description)
            case .success(let (item, supportID)):
                let catalog = pieceCatalog
                let outcome = await commit { session throws(EditSessionError) in
                    try session.apply(
                        PiecePlacing.adding(item, on: supportID, in: session.layout), named: "Add \(item.id)",
                        measuringSeats: { StudioModel.seat(of: $0, in: catalog) })
                }
                guard case .applied = outcome else { return }
                selectedItemID = item.id
                focusCanvasAfterAdding(byPointer: byPointer)
            }
        }
    }
#endif
