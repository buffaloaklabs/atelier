#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Editing by hand: selecting, dragging with live checks, the keys and the inspector's controls. Every change goes
    /// through `apply`, so it commits off the main actor as one undoable step and reports a problem as `notice`.
    extension StudioModel {
        /// The layout drawn: the drag's last accepted preview while dragging (and until its commit lands), else the
        /// session's layout.
        public var displayedLayout: Layout? {
            dragPreview ?? session?.layout
        }

        /// The report the inspector reads: the live check's hard report during a drag, else the session's.
        public var displayedReport: RuleReport? {
            if isDragging, let hard = liveCheck?.hard { return hard }
            return session?.report
        }

        /// The plan drawn on the canvas for the active variant: during a drag the scene last rebuilt with a live
        /// check's overlays, else the session's plan.
        public var displayedScene: PlanScene? {
            if let dragScene { return dragScene }
            return activeVariant.flatMap(planScene(for:))
        }

        /// What the canvas moves without a new scene: the items the drag moved, by how far they stand from where the
        /// drawn scene has them (decision 256).
        public var canvasDrag: PlanCanvas.Drag? {
            guard let preview = dragPreview, let drawn = dragSceneLayout ?? session?.layout else { return nil }
            guard let itemID = draggedItemID, let moved = preview.item(itemID), let shown = drawn.item(itemID) else {
                return nil
            }
            let ids = Set(
                preview.items.filter { item in drawn.item(item.id).map { $0.position != item.position } ?? false }
                    .map(\.id))
            return PlanCanvas.Drag(itemIDs: ids.union([itemID]), translation: moved.position - shown.position)
        }

        // MARK: Selection

        /// Selects the topmost item at a room point (`ItemHitTest`); nothing there clears the selection.
        public func select(at roomPoint: Vec2) {
            guard let layout = displayedLayout else { return }
            selectedItemID = ItemHitTest.item(at: roomPoint, in: layout)
        }

        // MARK: Dragging

        /// Starts dragging `itemID` from `roomPoint`. A locked item does not drag: the notice says how to unlock it.
        public func beginDrag(itemID: String, at roomPoint: Vec2) {
            cancelDrag()
            guard let selectedRoom, let activeVariant, let session, let item = session.layout.item(itemID) else {
                return
            }
            selectedItemID = itemID
            if item.locked {
                notice = Notice(message: "\(itemID) is locked. Unlock it in the inspector to move it.")
                return
            }
            let checker = LiveChecker(room: session.room, profile: session.profile)
            let key = StudioModel.key(selectedRoom, activeVariant)
            let listener = Task { [weak self] in
                for await check in checker.checks {
                    guard let self else { return }
                    self.receive(check, key: key)
                }
            }
            drag = DragState(
                key: key, itemID: itemID, grab: roomPoint, start: item.position, checker: checker, listener: listener)
            draggedItemID = itemID
            rebuildSchedule = SceneRebuildSchedule()
            notice = nil
        }

        /// Moves the dragged item by the pointer's offset from where the drag began, through `EditSession.preview`; an
        /// accepted move is drawn and sent to the live checker, and a refused one keeps the last accepted preview.
        public func drag(to roomPoint: Vec2) {
            guard var state = drag, let session, StudioModel.key(selectedRoom ?? "", activeVariant ?? "") == state.key
            else { return }
            let target = state.start + (roomPoint - state.grab)
            let result = session.preview(.move(itemID: state.itemID, position: target))
            if let refusal = result.refused.first {
                state.refusal = refusal
                drag = state
                return
            }
            guard let layout = result.layout else {
                // A move the validator rejects; the last accepted preview stays.
                drag = state
                return
            }
            state.refusal = nil
            state.preview = layout
            state.generation += 1
            drag = state
            dragPreview = layout
            state.checker.submit(layout, generation: state.generation)
        }

        /// Ends the drag: applies the last accepted move as one step, or, when the pointer was released where the move
        /// is refused, leaves the layout as it was and posts the refusal.
        public func endDrag() async {
            guard let state = drag else { return }
            stopDrag(state)
            if let refusal = state.refusal {
                notice = Notice(message: refusal.message)
                clearDragDrawing()
                return
            }
            guard let preview = state.preview, let item = preview.item(state.itemID) else {
                clearDragDrawing()
                return
            }
            // The preview stays drawn until the commit lands, so the item does not jump back meanwhile.
            await apply(.move(itemID: state.itemID, position: item.position))
            if drag == nil { clearDragDrawing() }
        }

        /// Abandons the drag (Escape): nothing is applied.
        public func cancelDrag() {
            guard let state = drag else { return }
            stopDrag(state)
            clearDragDrawing()
        }

        private func stopDrag(_ state: DragState) {
            drag = nil
            draggedItemID = nil
            state.checker.finish()
            state.listener.cancel()
            waitingRebuild?.cancel()
            waitingRebuild = nil
            _ = rebuildSchedule.dragEnded()
        }

        private func clearDragDrawing() {
            dragPreview = nil
            dragScene = nil
            dragSceneLayout = nil
            liveCheck = nil
        }

        /// A live check arrived: keep it when it is the newest for this drag, and rebuild the scene as
        /// `SceneRebuildSchedule` says.
        private func receive(_ check: LiveChecker.Check, key: String) {
            guard let state = drag, state.key == key, check.generation >= (liveCheck?.generation ?? 0) else { return }
            liveCheck = check
            let now = ProcessInfo.processInfo.systemUptime
            switch rebuildSchedule.checkArrived(at: now) {
            case .now:
                rebuildDragScene()
                rebuildSchedule.rebuilt(at: now)
            case .at(let time):
                waitingRebuild = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(max(time - ProcessInfo.processInfo.systemUptime, 0)))
                    guard let self, !Task.isCancelled, self.drag?.key == key else { return }
                    self.rebuildDragScene()
                    self.rebuildSchedule.rebuilt(at: ProcessInfo.processInfo.systemUptime)
                    self.waitingRebuild = nil
                }
            case .alreadyWaiting:
                break
            }
        }

        /// Builds the drag's scene from the newest live check: its layout with the hard report's overlays.
        private func rebuildDragScene() {
            guard let check = liveCheck, let session else { return }
            dragScene = PlanSceneBuilder.build(
                room: session.room.room, layout: check.layout, report: check.hard, options: PlanOptions())
            dragSceneLayout = check.layout
        }

        // MARK: The selected item

        /// Turns the selection to the next allowed yaw (`RotationStep`), counterclockwise or clockwise.
        public func rotateSelected(counterclockwise: Bool) async {
            guard let session, let id = selectedItemID, let item = session.layout.item(id) else { return }
            guard
                let yaw = RotationStep.next(
                    for: item, in: session.layout, room: session.room, profile: session.profile,
                    counterclockwise: counterclockwise)
            else {
                notice = Notice(message: "\(id) has no other direction to turn to in this room.")
                return
            }
            await apply(.rotate(itemID: id, yawDegrees: yaw))
        }

        /// Moves the selection by `offset` meters, one step (the arrow keys: 1″, or 1′ with Shift).
        public func nudgeSelected(by offset: Vec2) async {
            guard let session, let id = selectedItemID, let item = session.layout.item(id) else { return }
            await apply(.move(itemID: id, position: item.position + offset))
        }

        public func setSelectedLocked(_ locked: Bool) async {
            guard let id = selectedItemID, session?.layout.item(id) != nil else { return }
            await apply(locked ? .lock(itemID: id) : .unlock(itemID: id))
        }

        /// Removes the selection (and what rests on it); the selection clears when the removal applies.
        public func removeSelected() async {
            guard let id = selectedItemID, session?.layout.item(id) != nil else { return }
            if case .applied = await apply(.remove(itemID: id)), selectedItemID == id { selectedItemID = nil }
        }

        /// Gives the selection a new size from text typed in feet and inches (`Length.parse`); `nil` or empty keeps a
        /// dimension. Text that is not a length changes nothing and says so.
        public func resizeSelected(width: String?, depth: String?, height: String?) async {
            guard let session, let id = selectedItemID, let item = session.layout.item(id) else { return }
            var size = item.size
            for (text, path) in [(width, \ItemSize.width), (depth, \ItemSize.depth), (height, \ItemSize.height)] {
                guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                guard let meters = Length.parse(text) else {
                    notice = Notice(
                        message: "“\(text)” is not a length. Type feet and inches, such as 6′ 6″, or meters, such as "
                            + "2 m.")
                    return
                }
                size[keyPath: path] = meters
            }
            guard size != item.size else { return }
            await apply(.resize(itemID: id, size: size))
        }

        /// Adds a new floor item of `kind` (`ItemFactory`) at the room outline's centroid and selects it.
        public func add(_ kind: FurnitureKind) async {
            guard let session else { return }
            let item = ItemFactory.item(
                kind: kind, at: session.room.room.outlinePolygon.centroid, in: session.layout)
            if case .applied = await apply(.place(item: item)) { selectedItemID = item.id }
        }
    }
#endif
