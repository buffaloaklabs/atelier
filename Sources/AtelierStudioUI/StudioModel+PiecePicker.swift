#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The checks `PieceFit` runs for the picker; tests pass a stand-in.
    typealias PieceFitChecker =
        @Sendable (Piece, Layout, String, PreparedRoom, DesignProfile?, String?) -> PieceFitCell

    extension StudioModel {
        /// A picker cell's place: a layout and a piece.
        struct CellKey: Hashable, Sendable {
            var variant: String
            var pieceID: String
        }

        /// The piece picker: the catalog's pieces of the selected item's kind as columns over the room's layouts as
        /// rows, each cell checked off the main actor.
        struct PiecePickerState {
            var itemID: String
            var kind: FurnitureKind
            var pieces: [Piece]
            var variants: [String]
            var cells: [CellKey: PieceFitCell]
            /// Each cell's plan, built off the main actor with the cell.
            var scenes: [CellKey: PlanScene] = [:]
            var isChecking: Bool
            /// Each row's layout as the picker read it, for its title.
            var layouts: [String: Layout]
        }

        /// What a cached cell was computed from (the plan review's I9): served only while all four are unchanged. The
        /// profile changes under a layout when the playbook is read again (decision 1250).
        struct CachedCell {
            var layout: Layout
            var piece: Piece
            var room: Room
            var profile: DesignProfile?
            var cell: PieceFitCell
            var scene: PlanScene
        }

        /// The most cells the picker's cache keeps; it is emptied past this.
        static let maximumCachedCells = 500

        /// Whether a piece may be chosen for the selection: an unlocked item is selected, and the terms of
        /// `canChangeStyle` hold (no drag, no repair or improve shown, not Compare All), with no other sheet up.
        var canChoosePiece: Bool {
            guard canChangeStyle, !isRepairing, !isImproving, !showsStyleGallery, pieceSheet == nil,
                piecePicker == nil, let id = selectedItemID, let item = session?.layout.item(id)
            else { return false }
            return !item.locked
        }

        /// The room the picker's cells are drawn in.
        var pickerRoom: Room? { openRoom?.room.room }

        /// The piece the selected item names, when the catalog holds it.
        var selectedPiece: Piece? {
            guard let id = selectedItemID, let pieceID = session?.layout.item(id)?.pieceID else { return nil }
            return pieces.first { $0.id == pieceID }
        }

        /// Opens the picker for the selected item and starts its checks.
        func openPiecePicker() {
            guard canChoosePiece, let openRoom, let session, let itemID = selectedItemID,
                let item = session.layout.item(itemID)
            else { return }
            let order: [Piece.Status] = [.owned, .chosen, .considering]
            let candidates = pieces.filter { $0.kind == item.kind }.sorted { a, b in
                let (ra, rb) = (order.firstIndex(of: a.status) ?? 3, order.firstIndex(of: b.status) ?? 3)
                return ra != rb ? ra < rb : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            // The strip's order is the project's; read it from the store, since the strip may not be filled yet.
            var names = (try? openRoom.store.manifest().variants.map(\.name)) ?? variants.map(\.id)
            if names.isEmpty, let activeVariant { names = [activeVariant] }
            if let activeVariant, let index = names.firstIndex(of: activeVariant) {
                names.remove(at: index)
                names.insert(activeVariant, at: 0)
            }
            var layouts: [String: Layout] = [:]
            for name in names {
                if let opened = sessions[StudioModel.key(openRoom.slug, name)] {
                    layouts[name] = opened.layout
                } else if let stored = try? openRoom.store.layout(variant: name) {
                    layouts[name] = stored
                }
            }
            names = names.filter { layouts[$0] != nil }
            var cells: [CellKey: PieceFitCell] = [:]
            var scenes: [CellKey: PlanScene] = [:]
            var pending: [(CellKey, Piece, Layout)] = []
            for name in names {
                guard let layout = layouts[name] else { continue }
                let profile = self.profile(for: layout)
                for piece in candidates {
                    let key = CellKey(variant: name, pieceID: piece.id)
                    if let cached = pieceFitCache[cacheKey(openRoom.slug, key)], cached.layout == layout,
                        cached.piece == piece, cached.room == openRoom.room.room, cached.profile == profile
                    {
                        cells[key] = cached.cell
                        scenes[key] = cached.scene
                    } else {
                        pending.append((key, piece, layout))
                    }
                }
            }
            piecePicker = PiecePickerState(
                itemID: itemID, kind: item.kind, pieces: candidates, variants: names, cells: cells, scenes: scenes,
                isChecking: !pending.isEmpty, layouts: layouts)
            pickerGeneration += 1
            let generation = pickerGeneration
            let room = openRoom.room
            let slug = openRoom.slug
            let playbook = playbook
            let checker = pieceFitChecker
            let outlines = pieceOutlines
            pickerTask = Task.detached(priority: .userInitiated) { [weak self] in
                for (key, piece, layout) in pending {
                    guard !Task.isCancelled else { return }
                    let profile = StudioModel.profile(for: layout, in: playbook)
                    let cell = checker(piece, layout, key.variant, room, profile, itemID)
                    guard !Task.isCancelled else { return }
                    let scene = StudioModel.thumbnail(
                        room: room.room, layout: cell.layout, report: cell.report, outlines: outlines)
                    await self?.receive(
                        cell, scene: scene, for: key, layout: layout, piece: piece, room: room, profile: profile,
                        slug: slug, generation: generation)
                }
                await self?.finishChecking(generation: generation)
            }
        }

        /// The playbook was read again and the profiles named in `changed` are others now: an open picker with a layout
        /// under one of them is opened again, which checks those layouts again.
        func recheckPiecePicker(profilesChanged changed: Set<String>) {
            guard let state = piecePicker,
                state.layouts.values.contains(where: { $0.provenance.profileID.map(changed.contains) == true })
            else { return }
            closePiecePicker()
            openPiecePicker()
        }

        /// Keeps a cell that lands for the picker still open, whose row's layout and column's piece are those it was
        /// computed for; drops it otherwise, and when its profile is no longer the layout's.
        private func receive(
            _ cell: PieceFitCell, scene: PlanScene, for key: CellKey, layout: Layout, piece: Piece, room: PreparedRoom,
            profile: DesignProfile?, slug: String, generation: Int
        ) {
            guard self.profile(for: layout) == profile else { return }
            if pieceFitCache.count >= StudioModel.maximumCachedCells { pieceFitCache = [:] }
            if currentLayout(of: key.variant, in: slug) == layout {
                pieceFitCache[cacheKey(slug, key)] = CachedCell(
                    layout: layout, piece: piece, room: room.room, profile: profile, cell: cell, scene: scene)
            }
            guard pickerGeneration == generation, var state = piecePicker else { return }
            guard currentLayout(of: key.variant, in: slug) == layout,
                pieces.first(where: { $0.id == piece.id }) == piece, openRoom?.room.room == room.room
            else { return }
            state.cells[key] = cell
            state.scenes[key] = scene
            piecePicker = state
        }

        private func finishChecking(generation: Int) {
            guard pickerGeneration == generation else { return }
            piecePicker?.isChecking = false
        }

        /// The variant's layout as the window holds it: its open session's, else as stored.
        private func currentLayout(of variant: String, in slug: String) -> Layout? {
            if let opened = sessions[StudioModel.key(slug, variant)] { return opened.layout }
            guard openRoom?.slug == slug else { return nil }
            return piecePicker?.layouts[variant]
        }

        private func cacheKey(_ slug: String, _ key: CellKey) -> String {
            "\(slug)/\(key.variant)/\(key.pieceID)"
        }

        /// Waits until the picker's checks end, for tests and screenshots.
        func waitForPiecePicker() async {
            await pickerTask?.value
        }

        /// Closes the picker and cancels its checks; a cell in flight finishes within its cap and is dropped.
        func closePiecePicker() {
            pickerTask?.cancel()
            pickerTask = nil
            pickerGeneration += 1
            piecePicker = nil
        }

        /// `setPiece` on the selected item through `apply`: one step, "Choose Piece for <id>".
        func usePiece(_ id: String) async {
            guard let itemID = piecePicker?.itemID ?? selectedItemID, let piece = pieces.first(where: { $0.id == id })
            else { return }
            closePiecePicker()
            await apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece)))
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// The active cell's repaired layout through `EditSession.replace`, "Choose Piece for <id>", actor `.solver`.
        func usePieceAndMoveOthers(_ id: String) async {
            guard let state = piecePicker, let activeVariant,
                let cell = state.cells[CellKey(variant: activeVariant, pieceID: id)],
                case .fitsAfterMoving = cell.verdict
            else { return }
            let layout = cell.layout
            let itemID = state.itemID
            let basis = state.layouts[activeVariant]
            closePiecePicker()
            await waitForQueuedCommits()
            // The repair was made from the layout the picker opened over; one changed since would be overwritten.
            guard session?.layout == basis else {
                notice = Notice(
                    message: "The layout changed since the piece was checked, so its moves were not applied; choose "
                        + "the piece again.")
                return
            }
            guard session?.layout.item(itemID)?.pieceID != id || session?.layout != layout else { return }
            _ = await commit { session throws(EditSessionError) in
                try session.replace(with: layout, named: "Choose Piece for \(itemID)", actor: .solver)
            }
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// `setPiece` with no piece on the selected item.
        func clearPiece() async {
            guard let itemID = selectedItemID, session?.layout.item(itemID)?.pieceID != nil else { return }
            await apply(.setPiece(itemID: itemID, piece: nil))
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Whether the selected item's size differs from its piece's in the catalog.
        var selectedSizeDiffersFromPiece: Bool {
            guard let piece = selectedPiece, let id = selectedItemID, let item = session?.layout.item(id) else {
                return false
            }
            return item.size != piece.size
        }

        /// `setPiece` again with the catalog's current size.
        func updatePieceSize() async {
            guard selectedSizeDiffersFromPiece, let piece = selectedPiece, let itemID = selectedItemID else { return }
            await apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece)))
        }
    }
#endif
