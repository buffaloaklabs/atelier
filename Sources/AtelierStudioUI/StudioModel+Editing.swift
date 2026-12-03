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

        /// The report the inspector reads: during a drag, and from release until its commit lands, the hard report of
        /// the layout drawn (the latest live check's, or the released layout's), so the invalid banner never drops
        /// out; else the session's.
        public var displayedReport: RuleReport? {
            if dragPreview != nil, let hard = releaseReport ?? liveCheck?.hard { return hard }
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
            // The layout drawn, which holds a released drag's move until its commit lands, so grabbing the item again
            // meanwhile starts where it is drawn (decision 259).
            guard let selectedRoom, let activeVariant, let session, let base = displayedLayout,
                let item = base.item(itemID)
            else { return }
            selectedItemID = itemID
            if item.locked {
                notice = Notice(message: "\(itemID) is locked. Unlock it in the inspector to move it.")
                return
            }
            let bounds = displayedScene?.bounds
            let checker = LiveChecker(room: session.room, profile: session.profile)
            let key = StudioModel.key(selectedRoom, activeVariant)
            let listener = Task { [weak self] in
                for await check in checker.checks {
                    guard let self else { return }
                    self.receive(check, from: checker)
                }
            }
            // Nothing of the last drag carries over: its checks, its scene, its released report.
            liveCheck = nil
            releaseReport = nil
            dragScene = nil
            dragSceneLayout = nil
            dragBounds = bounds
            if base != session.layout {
                // The last drag's move is still landing: draw it, so this drag's items move from where they show.
                dragPreview = base
                var scene = PlanSceneBuilder.build(
                    room: session.room.room, layout: base, report: nil, options: StudioModel.planOptions)
                if let bounds { scene.bounds = bounds }
                dragScene = scene
                dragSceneLayout = base
            }
            drag = DragState(
                key: key, itemID: itemID, base: base, grab: roomPoint, start: item.position, checker: checker,
                listener: listener)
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
            let result = EditApplier.apply(
                [.move(itemID: state.itemID, position: target)], to: state.base, in: session.room,
                profile: session.profile)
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
            guard let preview = state.preview, let item = preview.item(state.itemID), let session else {
                clearDragDrawing()
                return
            }
            // The last live check may be of an earlier position; the banner shows the released one's until the
            // commit lands.
            if liveCheck?.layout != preview {
                releaseReport = RuleCatalog.standard.evaluate(
                    prepared: session.room, layout: preview, mode: .hardOnly, profile: session.profile)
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
            dragBounds = nil
            liveCheck = nil
            releaseReport = nil
        }

        /// A live check arrived: keep it when it is the newest for this drag, and rebuild the scene as
        /// `SceneRebuildSchedule` says.
        private func receive(_ check: LiveChecker.Check, from checker: LiveChecker) {
            guard let state = drag, state.checker === checker, check.generation >= (liveCheck?.generation ?? 0) else {
                return
            }
            let key = state.key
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
            var scene = PlanSceneBuilder.build(
                room: session.room.room, layout: check.layout, report: check.hard, options: StudioModel.planOptions)
            if let dragBounds { scene.bounds = dragBounds }
            dragScene = scene
            dragSceneLayout = check.layout
        }

        // MARK: The selected item

        /// Turns the selection to the next allowed yaw (`RotationStep`), counterclockwise or clockwise, from its yaw as it
        /// stands when the commit runs, so quick presses each turn one more step.
        public func rotateSelected(counterclockwise: Bool) async {
            guard let session, let id = selectedItemID, let item = session.layout.item(id) else { return }
            guard
                RotationStep.next(
                    for: item, in: session.layout, room: session.room, profile: session.profile,
                    counterclockwise: counterclockwise) != nil
            else {
                notice = Notice(message: "\(id) has no other direction to turn to in this room.")
                return
            }
            await apply(computing: { session in
                guard let item = session.layout.item(id),
                    let yaw = RotationStep.next(
                        for: item, in: session.layout, room: session.room, profile: session.profile,
                        counterclockwise: counterclockwise)
                else { return nil }
                return .rotate(itemID: id, yawDegrees: yaw)
            })
        }

        /// Moves the selection by `offset` meters from where it stands when the commit runs, one step each (the arrow
        /// keys: 1″, or 1′ with Shift).
        public func nudgeSelected(by offset: Vec2) async {
            guard let id = selectedItemID, session?.layout.item(id) != nil else { return }
            await apply(computing: { session in
                session.layout.item(id).map { .move(itemID: id, position: $0.position + offset) }
            })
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
            var typed: [Double?] = []
            for text in [width, depth, height] {
                guard let text, !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                    typed.append(nil)
                    continue
                }
                guard let meters = Length.parse(text) else {
                    notice = Notice(
                        message: "“\(text)” is not a length. Type feet and inches, such as 6′ 6″, or meters, such as "
                            + "2 m.")
                    return
                }
                typed.append(meters)
            }
            let (newWidth, newDepth, newHeight) = (typed[0], typed[1], typed[2])
            let wanted = ItemSize(
                width: newWidth ?? item.size.width, depth: newDepth ?? item.size.depth,
                height: newHeight ?? item.size.height)
            guard wanted != item.size else { return }
            // The dimensions typed, over the item's size as it stands when the commit runs.
            await apply(computing: { session in
                guard let current = session.layout.item(id)?.size else { return nil }
                let size = ItemSize(
                    width: newWidth ?? current.width, depth: newDepth ?? current.depth,
                    height: newHeight ?? current.height)
                return .resize(itemID: id, size: size)
            })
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
