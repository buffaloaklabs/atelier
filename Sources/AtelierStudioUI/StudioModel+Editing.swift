#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Editing by hand: selecting, dragging with live checks, the keys and the inspector's controls. Every change goes
    /// through `apply`, so it commits off the main actor as one undoable step and reports a problem as `notice`.
    extension StudioModel {
        /// The layout drawn: the drag's last accepted preview while dragging (and until its commit lands), else the
        /// session's layout.
        var displayedLayout: Layout? {
            dragPreview ?? session?.layout
        }

        /// The report the inspector reads: during a drag, and from release until its commit lands, the hard report of
        /// the layout drawn (the latest live check's, else the released layout's, which a drag grabbed before that
        /// release lands starts with), so the invalid banner never drops out; else the session's.
        var displayedReport: RuleReport? {
            if dragPreview != nil, let hard = liveCheck?.hard ?? releaseReport { return hard }
            return session?.report
        }

        /// The plan drawn on the canvas for the active variant: during a drag the scene last rebuilt with a live
        /// check's overlays, else the session's plan.
        var displayedScene: PlanScene? {
            if let dragScene { return dragScene }
            return activeVariant.flatMap(planScene(for:))
        }

        /// What the canvas moves without a new scene: the items the drag moved, by how far they stand from where the
        /// drawn scene has them (decision 256).
        var canvasDrag: PlanCanvas.Drag? {
            guard let preview = dragPreview, let drawn = dragSceneLayout ?? session?.layout else { return nil }
            // Every mover moves by the same offset (decision 621), so the first one drawn in both gives it.
            guard
                let lead = draggedItemIDs.first(where: { preview.item($0) != nil && drawn.item($0) != nil }),
                let moved = preview.item(lead), let shown = drawn.item(lead)
            else { return nil }
            let ids = Set(
                preview.items.filter { item in drawn.item(item.id).map { $0.position != item.position } ?? false }
                    .map(\.id))
            return PlanCanvas.Drag(itemIDs: ids.union(draggedItemIDs), translation: moved.position - shown.position)
        }

        // MARK: Selection

        /// Selects the topmost item at a room point (`ItemHitTest`) alone; nothing there clears the selection. With
        /// `extending` (Shift or ⌘ held), the item is added to the selection, or taken out when it is in it, and a
        /// click on empty floor changes nothing (decision 620).
        func select(at roomPoint: Vec2, extending: Bool = false) {
            guard let layout = displayedLayout else { return }
            let hit = ItemHitTest.item(at: roomPoint, in: layout)
            if extending {
                if let hit { selection.toggle(hit) }
            } else {
                selectedItemID = hit
            }
        }

        // MARK: The canvas's gesture

        /// The canvas's drag gesture moved to `point` (room meters). `gesture` tells one gesture from the next (the
        /// canvas passes where it began, in view points), and its first move grabs the item under `start`, its start in
        /// room meters. A gesture canceled with Escape is ignored until it ends (`CanvasGestureState`, decision 266).
        /// With `standing` (Option held) the item dragged stands on the piece under the pointer (decision 1834). Returns
        /// whether this move began the gesture.
        @discardableResult
        func gestureMoved(
            _ gesture: Vec2, from start: Vec2?, to point: Vec2, extending: Bool = false, standing: Bool = false
        ) -> Bool {
            switch canvasGesture.changed(gesture) {
            case .ignore:
                return false
            case .begin:
                if let start, let layout = displayedLayout, let id = ItemHitTest.item(at: start, in: layout) {
                    beginDrag(itemID: id, at: start, extending: extending)
                } else if let start {
                    beginSelecting(from: start, extending: extending)
                }
                drag(to: point, standing: standing)
                selectRectangle(to: point)
                return true
            case .move:
                drag(to: point, standing: standing)
                selectRectangle(to: point)
                return false
            }
        }

        /// The canvas's drag gesture ended. The gesture's state changes at once, so the next gesture begins afresh, and
        /// so does the drag's release (`releaseDrag`), so a press that follows cannot cancel the drag before its move
        /// is recorded (decision 297); only the commit runs in the task returned, `nil` when the gesture was canceled
        /// or there is nothing to commit.
        @discardableResult
        func gestureEnded() -> Task<Void, Never>? {
            stopSelecting()
            guard canvasGesture.ended(), let commit = releaseDrag() else { return nil }
            return Task { await commit() }
        }

        /// Escape: abandons the drag and the rest of the gesture under way. Returns whether there was either.
        func escapePressed() -> Bool {
            if pendingMountedKind != nil, !isDragging {
                cancelAdding()
                return true
            }
            let canceledGesture = canvasGesture.cancel()
            if let rectangle = selectionRectangle {
                selection = rectangle.before
                if let layout = displayedLayout { selection.keep(in: layout) }
                stopSelecting()
            }
            guard isDragging || canceledGesture else { return false }
            cancelDrag()
            return true
        }

        // MARK: Selecting with a rectangle (decision 1862)

        /// Starts a selection rectangle at `roomPoint`, on empty floor. Not while an item added by hand waits for a click.
        private func beginSelecting(from roomPoint: Vec2, extending: Bool) {
            guard pendingMountedKind == nil, let selectedRoom, let activeVariant else { return }
            selectionRectangleKey = StudioModel.key(selectedRoom, activeVariant)
            selectionRectangle = SelectionRectangle(
                start: roomPoint, end: roomPoint, before: selection, isExtending: extending)
        }

        /// Draws the rectangle to `roomPoint` and selects what it overlaps, so the plan shows the choice as it is made.
        /// A rectangle begun in another layout ends.
        private func selectRectangle(to roomPoint: Vec2) {
            guard var rectangle = selectionRectangle else { return }
            guard let layout = displayedLayout,
                selectionRectangleKey == StudioModel.key(selectedRoom ?? "", activeVariant ?? "")
            else {
                stopSelecting()
                return
            }
            rectangle.end = roomPoint
            selectionRectangle = rectangle
            let chosen = rectangle.selection(in: layout)
            if chosen != selection { selection = chosen }
        }

        /// Takes the rectangle away and keeps what it selected.
        func stopSelecting() {
            if selectionRectangle != nil { selectionRectangle = nil }
            selectionRectangleKey = nil
        }

        // MARK: Dragging

        /// Starts dragging `itemID` from `roomPoint`. When `itemID` is selected the drag moves the whole selection;
        /// otherwise it selects `itemID` alone, or with `extending` adds it, and moves the selection (decision 621). One
        /// item moves alone, and a locked one does not drag; of several, `GroupMove.movers` move together, and locked
        /// items stay put without holding the rest back. When nothing would move, the notice says how to unlock it.
        func beginDrag(itemID: String, at roomPoint: Vec2, extending: Bool = false) {
            cancelDrag()
            cancelAdding()
            // No drag while the house is moved (decision 755).
            guard !isMovingHouse else { return }
            // The layout drawn, which holds a released drag's move until its commit lands, so grabbing the item again
            // meanwhile starts where it is drawn (decision 259).
            guard let selectedRoom, let activeVariant, let session, let base = displayedLayout,
                let item = base.item(itemID)
            else { return }
            if !selection.contains(itemID) {
                if extending { selection.toggle(itemID) } else { selectedItemID = itemID }
            }
            let movers: [String]
            if selection.count > 1 {
                movers = GroupMove.movers(
                    of: selection.itemIDs, in: base, tolerance: session.room.constants.restingTolerance)
                guard !movers.isEmpty else {
                    notice = Notice(
                        message: "The selected items are locked, or carry a locked item. Unlock them to move them.")
                    return
                }
            } else {
                guard !item.locked else {
                    notice = Notice(message: "\(itemID) is locked. Unlock it in the inspector to move it.")
                    return
                }
                movers = [itemID]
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
                // The last drag's move is still landing: draw it, so this drag's items move from where they show, with
                // its hard report and overlays until this drag's first live check, so the banner stays up (decision
                // 266).
                dragPreview = base
                if let release = pendingReleases.last(where: { $0.key == key && $0.layout == base }) {
                    dragScene = release.scene
                    releaseReport = release.report
                } else {
                    var scene = PlanSceneBuilder.build(
                        room: session.room.room, layout: base, report: nil, options: dragPlanOptions)
                    if let bounds { scene.bounds = bounds }
                    dragScene = scene
                }
                dragSceneLayout = base
            }
            nextDragToken += 1
            drag = DragState(
                token: nextDragToken, key: key, itemID: itemID, movers: movers, base: base, grab: roomPoint,
                checker: checker, listener: listener)
            draggedItemID = itemID
            draggedItemIDs = movers
            rebuildSchedule = SceneRebuildSchedule()
            notice = nil
        }

        /// Moves the dragged items by the pointer's offset from where the drag began, through `EditApplier`; an
        /// accepted move is drawn and sent to the live checker, and a refused one keeps the last accepted preview. With
        /// several items, one refused move refuses the whole position (decision 621). An item dragged off the piece it
        /// stands on comes down to the floor (`GroupMove.operations`, decision 1833). With `standing`, Option held, one
        /// item dragged over a piece stands on it (decision 1834); several move as without it.
        func drag(to roomPoint: Vec2, standing: Bool = false) {
            guard var state = drag, let session, StudioModel.key(selectedRoom ?? "", activeVariant ?? "") == state.key
            else { return }
            state.pointer = roomPoint
            state.standing = standing
            let tolerance = session.room.constants.restingTolerance
            var operations = GroupMove.operations(
                moving: state.movers, by: roomPoint - state.grab, in: state.base, room: session.room.room,
                tolerance: tolerance)
            var hover: StandingHover?
            // What Option would stand a cushion or lamp on, said while it is not held (decision 2067).
            var hinted: (itemID: String, hover: StandingHover)?
            if state.movers.count == 1, let item = state.base.item(state.movers[0]),
                standing || StandingHint.applies(to: item.kind)
            {
                let found = GroupMove.standing(
                    item.id, at: item.position + (roomPoint - state.grab), pointer: roomPoint, in: state.base,
                    room: session.room.room, tolerance: tolerance)
                switch found {
                case .nothingUnder: break
                case .unsuitable where !standing: break
                case .support(let id, _) where !standing:
                    if state.base.item(id)?.locked != true {
                        hinted = (item.id, StandingHover(supportID: nil, message: StandingHint.words(id)))
                    }
                case .unsuitable(let reason): hover = StandingHover(supportID: nil, message: reason)
                case .support(let id, let operation):
                    hover = StandingHover(supportID: id, message: "Stands on \(id)")
                    operations = [operation]
                }
            }
            defer { if standingHover != hover { standingHover = hover } }
            guard !operations.isEmpty else {
                drag = state
                return
            }
            let result = EditApplier.apply(
                operations, to: state.base, in: session.room, profile: session.profile, placesInClosets: true)
            if let refusal = result.refused.first {
                state.refusal = refusal
                drag = state
                if hover?.supportID != nil { hover = StandingHover(supportID: nil, message: refusal.message) }
                if let hinted { hover = hinted.hover }
                return
            }
            guard let layout = result.layout else {
                // A move the validator rejects; the last accepted preview stays.
                drag = state
                return
            }
            // One that already stands on something, or lands on it, needs no Option. A lamp keeps its `surface` mount
            // while it hangs over a lower table, so what it rests on is read.
            if let hinted,
                Resting.supports(of: layout.items, tolerance: tolerance)[hinted.itemID] == nil,
                Resting.builtIns(under: layout.items, in: session.room.room, tolerance: tolerance)[hinted.itemID] == nil
            {
                hover = hinted.hover
            }
            state.refusal = nil
            state.preview = layout
            state.operations = operations
            state.generation += 1
            drag = state
            dragPreview = layout
            state.checker.submit(layout, generation: state.generation)
        }

        /// Ends the drag: applies the last accepted move as one step, or, when the pointer was released where the move
        /// is refused, leaves the layout as it was and posts the refusal. A drag ended without a move falls back to the
        /// drawing of an earlier release still landing, and a release that lands while a later drag is under way or
        /// still landing leaves that drag's drawing alone (decision 262).
        func endDrag() async {
            await releaseDrag()?()
        }

        /// Ends the drag at once, on the main actor: stops it and records the pending release, whose drawing stays
        /// until its commit lands, and returns that commit; `nil` when there is no drag or nothing to commit (a refused
        /// or moveless drag, which this settles). Ending a drag in two halves keeps a press that follows the release
        /// from canceling the drag before its move is recorded, and the late commit from ending a later drag (decision
        /// 297).
        func releaseDrag() -> (@MainActor () async -> Void)? {
            guard let state = drag else { return nil }
            stopDrag(state)
            if let refusal = state.refusal {
                notice = Notice(message: refusal.message)
                showLatestRelease()
                return nil
            }
            let moves = state.operations
            guard let preview = state.preview, !moves.isEmpty, let session else {
                showLatestRelease()
                return nil
            }
            // The last live check may be of an earlier position; the banner shows the released one's until the
            // commit lands.
            let report =
                liveCheck.flatMap { $0.layout == preview ? $0.hard : nil }
                ?? RuleCatalog.standard.evaluate(
                    prepared: session.room, layout: preview, mode: .hardOnly, profile: session.profile)
            var scene = PlanSceneBuilder.build(
                room: session.room.room, layout: preview, report: report, options: canvasPlanOptions)
            if let dragBounds { scene.bounds = dragBounds }
            pendingReleases.append(
                PendingRelease(
                    token: state.token, key: state.key, operations: moves, layout: preview, report: report,
                    scene: scene))
            showLatestRelease()
            // The variant the drag moved in: a layout chosen after the release (⌘]) does not take its move.
            let target = activeTarget
            return { [self] in
                // The preview stays drawn until the commit lands, so the item does not jump back meanwhile.
                // Several items are one step, "Move 3 items", so one undo puts them all back (decision 622).
                await self.applyMeasuringSeats(
                    moves, named: GroupMove.stepName("Move", count: moves.count), to: target)
                self.pendingReleases.removeAll { $0.token == state.token }
                // A later drag under way draws itself; otherwise the latest release still landing, or the session.
                if self.drag == nil { self.showLatestRelease() }
            }
        }

        /// Abandons the drag (Escape): nothing is applied, and the drawing falls back to a release still landing.
        func cancelDrag() {
            guard let state = drag else { return }
            stopDrag(state)
            showLatestRelease()
        }

        /// Draws the latest release of the variant shown whose commit has not landed, or, with none, the session's
        /// layout and report.
        func showLatestRelease() {
            let key = selectedRoom.flatMap { room in activeVariant.map { StudioModel.key(room, $0) } }
            guard let release = pendingReleases.last(where: { $0.key == key }) else {
                clearDragDrawing()
                return
            }
            dragPreview = release.layout
            dragScene = release.scene
            dragSceneLayout = release.layout
            dragBounds = release.scene.bounds
            liveCheck = nil
            releaseReport = release.report
        }

        /// The session's layout with the moves of the releases still landing applied, as their commits will apply
        /// them: the layout a drag begins on.
        private func projectedLayout(for key: String, session: EditSession) -> Layout {
            var layout = session.layout
            for release in pendingReleases where release.key == key {
                let result = EditApplier.apply(
                    release.operations, to: layout, in: session.room, profile: session.profile, placesInClosets: true)
                if let moved = result.layout, result.refused.isEmpty { layout = moved }
            }
            return layout
        }

        /// A commit landed on `key`'s session: the drag under way there moves on from the layout that now includes
        /// it, so a nudge or turn queued before the grab is not lost (decision 262).
        func rebaseDrag(for key: String, session: EditSession) {
            guard var state = drag, state.key == key else { return }
            let base = projectedLayout(for: key, session: session)
            let movers = state.movers.filter { base.item($0) != nil }
            guard base != state.base, !movers.isEmpty else { return }
            state.base = base
            state.movers = movers
            draggedItemIDs = movers
            state.preview = nil
            state.operations = []
            // A check still in flight is of the old base: only checks of the moves made from here are shown.
            state.minimumGeneration = state.generation + 1
            drag = state
            // The last check and any rebuild waiting were of the old base, and the schedule starts over, so the next
            // check rebuilds the scene at once rather than waiting on a rebuild that was canceled (decision 266).
            liveCheck = nil
            waitingRebuild?.cancel()
            waitingRebuild = nil
            rebuildSchedule = SceneRebuildSchedule()
            if base != session.layout {
                // As `beginDrag` does: draw the new base, so an item the commit moved is not drawn shifted by the
                // drag's offset against a scene built before it moved.
                dragPreview = base
                var scene = PlanSceneBuilder.build(
                    room: session.room.room, layout: base, report: nil, options: dragPlanOptions)
                if let dragBounds { scene.bounds = dragBounds }
                dragScene = scene
                dragSceneLayout = base
            } else {
                dragPreview = nil
                dragScene = nil
                dragSceneLayout = nil
            }
            // Grabbed at `grab` when the items stood where the old base has them: the same offset from the new base.
            if let pointer = state.pointer { drag(to: pointer, standing: state.standing) }
        }

        private func stopDrag(_ state: DragState) {
            drag = nil
            defer {
                resumeWaiters()
                // A resize during the drag waited for it to end (decision 420).
                if let scale = pendingCanvasScale, canvasTextScaleTask == nil { canvasFitted(viewportScale: scale) }
            }
            draggedItemID = nil
            draggedItemIDs = []
            standingHover = nil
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

        /// A live check arrived: keep it when it is the newest for this drag and of its current base, and rebuild the
        /// scene as `SceneRebuildSchedule` says.
        func receive(_ check: LiveChecker.Check, from checker: LiveChecker) {
            guard let state = drag, state.checker === checker,
                check.generation >= max(state.minimumGeneration, liveCheck?.generation ?? 0)
            else { return }
            let key = state.key
            liveCheck = check
            resumeWaiters()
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

        // MARK: The canvas's text scale (decision 420)

        /// How long the canvas waits after a resize before choosing its text scale again.
        static let canvasTextScaleDebounce = Duration.milliseconds(150)

        /// What the canvas shows, as `canvasTextScaleKeys` records it: the room, the variant edited and the reference.
        /// A room's variants often share names (`good`), so the room is part of it.
        var shownPlanKeys: [String] {
            [
                selectedRoom, activeVariant, shownProposal.map { "proposal|\($0.id)" } ?? visibleReferenceVariant,
            ].map { $0 ?? "" }
        }

        /// Whether the text scale may be chosen now: outside a drag, or during one before the first choice, which a
        /// drag begun before the canvas was measured (`--drag`) would otherwise hold at 1 (decision 420), or during a
        /// screenshot launch's drag, which never ends (`choosesCanvasTextScaleDuringDrag`, decision 474).
        private var mayChooseCanvasTextScale: Bool {
            drag == nil || canvasTextScale.fittedScale == nil || choosesCanvasTextScaleDuringDrag
        }

        /// The canvas was fitted at `viewportScale` view points per scene unit: chooses the text scale its plans are
        /// built at again when the scale moved by more than `PlanTextScale.tolerance` from the one it chose for, or
        /// the canvas shows another room or other variants. The first choice is made at once, even during a drag; a
        /// later one after `canvasTextScaleDebounce`, the newest winning, and never during a drag, whose end makes it
        /// instead.
        func canvasFitted(viewportScale: Double) {
            let changed =
                canvasTextScaleKeys != shownPlanKeys && viewportScale > 0 && viewportScale.isFinite
            guard changed || canvasTextScale.needsChoosing(viewportScale: viewportScale) else {
                canvasTextScaleTask?.cancel()
                canvasTextScaleTask = nil
                pendingCanvasScale = nil
                return
            }
            pendingCanvasScale = viewportScale
            canvasTextScaleTask?.cancel()
            canvasTextScaleTask = nil
            guard mayChooseCanvasTextScale else { return }
            let delay = canvasTextScale.fittedScale == nil ? nil : StudioModel.canvasTextScaleDebounce
            canvasTextScaleGeneration += 1
            let generation = canvasTextScaleGeneration
            canvasTextScaleTask = Task { [weak self] in
                if let delay { try? await Task.sleep(for: delay) }
                guard let self else { return }
                if !Task.isCancelled { await self.chooseCanvasTextScale() }
                if self.canvasTextScaleGeneration == generation { self.canvasTextScaleTask = nil }
            }
        }

        /// Chooses the text scale for the waiting fitted scale off the main actor: the largest of
        /// `PlanTextScale.candidates` at which the plans shown leave no more labels unplaced than any candidate does
        /// (`PlanTextScale.choose`), so a room drawn too small for its labels at the target size takes smaller text.
        /// The work stops when the choice is canceled, and its result is thrown away unless the fitted scale, the room
        /// and the variants shown are still those it was made for.
        private func chooseCanvasTextScale() async {
            guard mayChooseCanvasTextScale, let scale = pendingCanvasScale else { return }
            let keys = shownPlanKeys
            let plans = shownPlans
            let candidates = PlanTextScale.candidates(viewportScale: scale)
            let work = Task.detached(priority: .userInitiated) {
                PlanTextScale.choose(from: candidates, shouldStop: { Task.isCancelled }) { textScale in
                    var options = StudioModel.planOptions
                    options.textScale = textScale
                    return plans.reduce(0) { count, plan in
                        let scene = PlanSceneBuilder.build(
                            room: plan.room, layout: plan.layout, report: plan.report, options: options)
                        return count + scene.unplacedLabels.count
                    }
                }
            }
            let chosen = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            if let beforeAdopting = beforeAdoptingCanvasTextScale { await beforeAdopting() }
            guard !Task.isCancelled, mayChooseCanvasTextScale, pendingCanvasScale == scale, shownPlanKeys == keys,
                let chosen
            else { return }
            let previous = canvasTextScale.current
            pendingCanvasScale = nil
            canvasTextScaleKeys = keys
            canvasTextScale.adopt(chosen, fittedScale: scale)
            canvasTextScaleAdoptions += 1
            if previous != chosen {
                dropRegions(atTextScale: previous)
                redrawAtNewTextScale()
            }
        }

        /// The scenes the model holds rather than builds on demand, built again at the new text scale: the releases
        /// still landing, and during a drag the drag's scene, so nothing is drawn at the old scale over the new region.
        private func redrawAtNewTextScale() {
            let options = canvasPlanOptions
            for index in pendingReleases.indices {
                let release = pendingReleases[index]
                guard let session = sessions[release.key] else { continue }
                var scene = PlanSceneBuilder.build(
                    room: session.room.room, layout: release.layout, report: release.report, options: options)
                scene.bounds = release.scene.bounds
                pendingReleases[index].scene = scene
            }
            if drag != nil {
                if liveCheck != nil {
                    rebuildDragScene()
                } else if dragScene != nil, let layout = dragSceneLayout, let session {
                    var scene = PlanSceneBuilder.build(
                        room: session.room.room, layout: layout, report: releaseReport, options: dragPlanOptions)
                    if let dragBounds { scene.bounds = dragBounds }
                    dragScene = scene
                }
            } else if !pendingReleases.isEmpty {
                showLatestRelease()
            }
        }

        /// Returns once no choice of the canvas's text scale is waiting or under way: a test awaits it.
        func waitForCanvasTextScale() async {
            while let task = canvasTextScaleTask {
                await task.value
                if canvasTextScaleTask == nil || task == canvasTextScaleTask { break }
            }
        }

        /// Returns once the canvas has a text scale chosen and no choice is waiting or under way: a screenshot awaits it,
        /// since the canvas may not have reported its size yet. Returns at once outside the edit mode or with no layout
        /// shown, where there is no canvas to measure. Returns `nil` when the scale was chosen, else why the shot is
        /// drawn without it: `limit` passed, or a choice ended without a scale and nothing asked for another
        /// (decision 474).
        ///
        /// A launch's drag (`--drag`) begins before the window is sized, so with `--window-size` the canvas's first
        /// choice is made during the drag at the window's default size, and the resize then waits for a drag that never
        /// ends. Here that waiting scale is chosen during the drag instead, and the drag's scene redrawn at it.
        @discardableResult
        func waitForFirstCanvasTextScale(limit: Duration = .seconds(10)) async -> String? {
            let clock = ContinuousClock()
            let deadline = clock.now + limit
            // When a choice last ended without adopting a scale.
            var unchosenSince: ContinuousClock.Instant?
            while mode == .edit, activeVariant != nil {
                // Checked before each wait for a choice too, so choices that keep arriving (a fitted scale that moves
                // back and forth) cannot hold the wait past its limit (the follow-ups review's M2; decision 476).
                guard clock.now < deadline else {
                    return "The canvas's text scale was not chosen within \(limit), so the plans are drawn at text "
                        + "scale \(canvasTextScale.current)."
                }
                if let task = canvasTextScaleTask {
                    let adoptions = canvasTextScaleAdoptions
                    await task.value
                    unchosenSince = canvasTextScaleAdoptions == adoptions ? clock.now : nil
                    continue
                }
                if canvasTextScale.fittedScale != nil, pendingCanvasScale == nil { return nil }
                if let pending = pendingCanvasScale, drag != nil, !choosesCanvasTextScaleDuringDrag {
                    choosesCanvasTextScaleDuringDrag = true
                    canvasFitted(viewportScale: pending)
                    continue
                }
                // A choice can end without a scale when the plans shown changed under it; the canvas then asks again,
                // so the wait gives it a moment before saying so.
                if let since = unchosenSince, clock.now - since > .milliseconds(500) {
                    return "The canvas's text scale could not be chosen, so the plans are drawn at text scale "
                        + "\(canvasTextScale.current)."
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return nil
        }

        /// Builds the drag's scene from the newest live check: its layout with the hard report's overlays.
        private func rebuildDragScene() {
            guard let check = liveCheck, let session else { return }
            var scene = PlanSceneBuilder.build(
                room: session.room.room, layout: check.layout, report: check.hard, options: dragPlanOptions)
            if let dragBounds { scene.bounds = dragBounds }
            dragScene = scene
            dragSceneLayout = check.layout
            resumeWaiters()
        }

        // MARK: Waiting, for tests

        /// Returns once the drag's newest live check is of generation `generation` or later, or the drag has ended:
        /// a test awaits this rather than a clock, so a loaded machine cannot fail it.
        func waitForLiveCheck(generation: Int) async {
            await waitUntil { model in
                model.drag == nil || (model.liveCheck?.generation ?? -1) >= generation
            }
        }

        /// Returns once the drag's scene has been rebuilt from a live check, or the drag has ended.
        func waitForDragScene() async {
            await waitUntil { model in model.drag == nil || model.dragScene != nil }
        }

        /// Returns once the drag's scene has been rebuilt from `layout`, or the drag has ended.
        func waitForDragScene(showing layout: Layout) async {
            await waitUntil { model in model.drag == nil || model.dragSceneLayout == layout }
        }

        /// Returns once `condition` holds, or the task is canceled (a test's time limit), so a regression fails the
        /// test rather than hanging the run.
        private func waitUntil(_ condition: @escaping @MainActor (StudioModel) -> Bool) async {
            guard !condition(self) else { return }
            let id = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    guard !Task.isCancelled else {
                        continuation.resume()
                        return
                    }
                    stateWaiters.append(StateWaiter(id: id, condition: condition, continuation: continuation))
                }
            } onCancel: {
                Task { @MainActor [weak self] in self?.resumeWaiter(id) }
            }
        }

        private func resumeWaiter(_ id: UUID) {
            guard let index = stateWaiters.firstIndex(where: { $0.id == id }) else { return }
            stateWaiters.remove(at: index).continuation.resume()
        }

        /// Resumes every waiter whose condition now holds.
        func resumeWaiters() {
            let ready = stateWaiters.filter { $0.condition(self) }
            stateWaiters.removeAll { $0.condition(self) }
            for waiter in ready { waiter.continuation.resume() }
        }

        // MARK: The selected item

        /// Turns the selection to the next allowed yaw (`RotationStep`), counterclockwise or clockwise, from its yaw as it
        /// stands when the commit runs, so quick presses each turn one more step. With `byFineStep` (Option-R, or
        /// Option-click on a turn button) it turns by `RotationStep.fineStepDegrees` instead, whatever the room and
        /// profile allow (decision 1398). One item only: a group does not turn (decision 620).
        func rotateSelected(counterclockwise: Bool, byFineStep: Bool = false) async {
            guard let session, let id = selectedItemID, let item = session.layout.item(id) else { return }
            if byFineStep {
                guard item.mount != .wall else {
                    notice = Self.wallItemTurnNotice
                    return
                }
                await apply(computing: { session in
                    session.layout.item(id).map {
                        .rotate(
                            itemID: id,
                            yawDegrees: RotationStep.fineStep(from: $0.yawDegrees, counterclockwise: counterclockwise))
                    }
                })
                return
            }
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

        /// What a fine turn or a typed yaw of a wall-mounted item posts: it keeps facing out from its wall, and R and
        /// Shift-R still turn it as before (decision 1398).
        static let wallItemTurnNotice = Notice(
            message: "A wall-mounted item faces out from its wall. R and Shift-R still turn it.")

        /// Turns the selected item to a yaw typed in the inspector; `setYaw(_:forItem:)` with the selection. Returns
        /// `false` when no single item is selected.
        @discardableResult
        func setSelectedYaw(_ text: String) async -> Bool {
            guard let id = selectedItemID else { return false }
            return await setYaw(text, forItem: id)
        }

        /// Turns `id` to a yaw typed in the inspector, in degrees (`RotationStep.typedYaw`), through the same edit as a
        /// turn (decision 1398), whether or not it is still selected, so a yaw typed before another item was clicked
        /// lands on the item it was typed for. Returns `false`, posting a notice, when the layout lacks the item, the
        /// text is not a number or the item is wall-mounted; `true` when the edit was sent, the applier then posting
        /// any refusal (a locked item), or when the item already has that yaw, which commits nothing. `target` is the
        /// layout it was typed in, since the next one opened may hold an item of the same ID; `nil` is the one shown.
        @discardableResult
        func setYaw(_ text: String, forItem id: String, in target: CommitTarget? = nil) async -> Bool {
            guard let session = openedSession(of: target), let item = session.layout.item(id) else { return false }
            guard item.mount != .wall else {
                notice = Self.wallItemTurnNotice
                return false
            }
            guard let yaw = RotationStep.typedYaw(text) else {
                notice = Notice(message: "“\(text)” is not a yaw. Type degrees counterclockwise, such as 45 or -15.")
                return false
            }
            guard abs(Angle.normalized(yaw - item.yawDegrees + 180) - 180) > 1e-9 else { return true }
            await apply(.rotate(itemID: id, yawDegrees: yaw), to: target)
            return true
        }

        /// Moves the selection by `offset` meters from where it stands when the commit runs, one step each (the arrow
        /// keys: 1″, or 1′ with Shift). Several items move together as one step, `GroupMove.movers` of them, locked
        /// ones staying put (decision 621). An item nudged off the piece it stands on comes down to the floor, as a drag
        /// brings it (decision 1833). One on a seat stops at the seat's back and arms (decision 1921).
        func nudgeSelected(by offset: Vec2) async {
            let (catalog, seats) = (pieceCatalog, seatReadings)
            if let id = selectedItemID {
                guard session?.layout.item(id) != nil else { return }
                await apply(computing: { session in
                    session.nudging([id], by: offset, measuringSeats: { seats.seat(of: $0, in: catalog) }).first
                })
                return
            }
            let ids = selection.itemIDs
            guard ids.count > 1, let session else { return }
            let tolerance = session.room.constants.restingTolerance
            guard !GroupMove.movers(of: ids, in: session.layout, tolerance: tolerance).isEmpty else {
                notice = Notice(
                    message: "The selected items are locked, or carry a locked item. Unlock them to move them.")
                return
            }
            await apply(computingGroup: { session in
                let movers = GroupMove.movers(of: ids, in: session.layout, tolerance: tolerance)
                let moves = session.nudging(
                    movers, by: offset, measuringSeats: { seats.seat(of: $0, in: catalog) })
                guard !moves.isEmpty else { return nil }
                return (moves, GroupMove.stepName("Move", count: moves.count))
            })
        }

        /// Locks or unlocks the selection. Several items are one step, "Lock 3 items", of those whose lock it changes
        /// in the layout as it stands when the commit runs; with none, nothing is written (decision 1535).
        func setSelectedLocked(_ locked: Bool) async {
            if let id = selectedItemID {
                guard session?.layout.item(id) != nil else { return }
                await apply(locked ? .lock(itemID: id) : .unlock(itemID: id))
                return
            }
            let ids = selection.itemIDs
            guard ids.count > 1 else { return }
            await apply(computingGroup: { session in
                let operations = GroupMove.operations(locking: locked, ids, in: session.layout)
                guard !operations.isEmpty else { return nil }
                return (operations, GroupMove.stepName(locked ? "Lock" : "Unlock", count: operations.count))
            })
        }

        /// Whether Delete removes the selection: an item is selected in the edited layout, no inspector text field has
        /// focus, nor the request's field, no drag is under way, no sheet is up (`isPresentingSheet`, decision 670),
        /// and the window is not in Compare All.
        var canRemoveSelection: Bool {
            if isPresentingSheet { return false }
            guard !selection.isEmpty, mode == .edit, !isTyping, !isDragging, repairProposal == nil,
                improvementProposal == nil, sendState == nil, let layout = session?.layout
            else { return false }
            return selection.itemIDs.contains { layout.item($0) != nil }
        }

        /// Whether a sheet of the window or a question over it is up, not counting `own`, which a designer's sheet reads
        /// with itself up. This is the one list of the window's sheets: a gate that a sheet holds reads it, and
        /// `everySheetOfTheWindowIsCounted` fails when one the window hosts is missing (decision 1965). `isAnySheetOpen`
        /// counts a listing row's sheet, the address, capture and piece sheets and a retexture, and `showsLayoutSheet`
        /// New Layout and Rename Layout.
        func isSheetUp(besides own: DesignerSheetKind? = nil) -> Bool {
            isAnySheetOpen || showsStyleGallery || piecePicker != nil || suggestionSheet != nil
                || repairProposal != nil || improvementProposal != nil
                || (designerSheet != nil && own != .designer) || (critiqueSheet != nil && own != .critique)
                || showsCritiqueResult || showsModelCalls || sendState != nil || houseRename != nil
                || showsGenerationSettings || showsAccountSettings || showsTaste || showsCatalogs
                || pendingVariantDeletion != nil || pendingRoomDeletion != nil || pendingPieceDeletion != nil
                || judgeAllStylesQuestion != nil
                || products?.importAllAsked != nil || productPreview?.phase == .asking
                || finishSheet != nil || coveringSheet != nil || roomUpdate != nil
                || closetAttachRequest != nil || closetSheet != nil || builtInSheet != nil || addRoomForm != nil
                || foundClosetRequest != nil || showsLayoutSheet || roomAbout != nil
        }

        /// Whether a sheet or a question is up (`isSheetUp`), or Quick Look over the window. Nothing the Edit menu does
        /// then reaches the layout behind it (decision 670), and another Mac's changes wait (decision 756).
        var isPresentingSheet: Bool {
            isSheetUp() || quickLookURL != nil
        }

        /// Whether the Edit menu's Undo, Redo and Delete act on the layout: the studio's window is key (no sheet, not
        /// Settings), no sheet is up and no text field beside the plan has focus. Otherwise they go to the text that
        /// has focus, through the responder chain (decision 670).
        var editMenuReachesLayout: Bool {
            studioWindowIsKey && !isPresentingSheet && !isTyping
        }

        /// Whether the Edit menu's Delete is on: only when it removes the selection, so the key otherwise reaches the
        /// text being typed in, in a sheet, Settings or the inspector (decision 670).
        var menuDeleteIsOn: Bool {
            editMenuReachesLayout && canRemoveSelection
        }

        /// Whether the Edit menu's Undo is on: always while it goes to text, else when the layout has a step to undo
        /// and undo is on (`undoIsOff`; decisions 259, 670 and 1233).
        var menuUndoIsOn: Bool {
            !editMenuReachesLayout || (session?.canUndo == true && !undoIsOff)
        }

        /// Whether the Edit menu's Redo is on, as `menuUndoIsOn`.
        var menuRedoIsOn: Bool {
            !editMenuReachesLayout || (session?.canRedo == true && !undoIsOff)
        }

        /// Removes the selection (and what rests on it); the selection clears when the removal applies. Several items
        /// are removed as one step, "Remove 3 items"; a locked one, or one carrying a locked item, is kept, selected,
        /// and the notice names it (decision 623).
        func removeSelected() async {
            if let id = selectedItemID {
                guard session?.layout.item(id) != nil else { return }
                if case .applied = await apply(.remove(itemID: id)), selectedItemID == id { selectedItemID = nil }
                return
            }
            let ids = selection.itemIDs
            guard ids.count > 1, let session else { return }
            let tolerance = session.room.constants.restingTolerance
            guard !GroupMove.movers(of: ids, in: session.layout, tolerance: tolerance).isEmpty else {
                notice = Notice(
                    message: "The selected items are locked, or carry a locked item. Unlock them to remove them.")
                return
            }
            // What is removed and what is kept are read from the layout as it stands when the commit runs, after the
            // edits queued before it, as a nudge is (decision 627).
            let outcome = await apply(computingGroup: { session in
                let removed = GroupMove.movers(of: ids, in: session.layout, tolerance: tolerance)
                guard !removed.isEmpty else { return nil }
                return (removed.map { .remove(itemID: $0) }, GroupMove.stepName("Remove", count: removed.count))
            })
            guard case .applied = outcome, let layout = self.session?.layout else { return }
            // What was kept is still there: the locked items and those carrying one.
            let kept = GroupMove.held(of: ids, in: layout, tolerance: tolerance)
            if !kept.isEmpty {
                notice = Notice(message: "Kept \(GroupMove.list(kept)), locked or carrying a locked item.")
            }
        }

        /// The session of `target`, or of the layout shown when it is `nil`.
        private func openedSession(of target: CommitTarget?) -> EditSession? {
            target.map { sessions[StudioModel.key($0.room, $0.variant)] } ?? session
        }

        /// Sets how high things stand on the seat or bed `id`, from text typed in feet and inches (`Length.parse`),
        /// whether or not it is still selected, in the layout `target` it was typed in or the one shown; what stands on
        /// it follows in the same step (decision 1875). Text that is not a length changes nothing and says so.
        func setSeatHeight(_ text: String, forItem id: String, in target: CommitTarget? = nil) async {
            guard let item = openedSession(of: target)?.layout.item(id) else { return }
            guard let meters = Length.parse(text) else {
                notice = Notice(
                    message:
                        "“\(text)” is not a length. Type feet and inches, such as 1′ 6″, or meters, such as 0.45 m.")
                return
            }
            guard item.seatHeight.map({ abs($0 - meters) > 1e-9 }) ?? true else { return }
            await apply(.setSeatHeight(itemID: id, height: meters), to: target)
        }

        /// Gives the selection a new size; `resize(_:width:depth:height:in:)` with the selected item.
        func resizeSelected(width: String?, depth: String?, height: String?) async {
            guard let id = selectedItemID else { return }
            await resize(id, width: width, depth: depth, height: height)
        }

        /// Gives the item `id` a new size from text typed in feet and inches (`Length.parse`), whether or not it is
        /// still selected, in the layout `target` it was typed in or the one shown (decision 1644); `nil` or empty keeps
        /// a dimension. Text that is not a length changes nothing and says so.
        func resize(
            _ id: String, width: String?, depth: String?, height: String?, in target: CommitTarget? = nil
        ) async {
            guard let session = openedSession(of: target), let item = session.layout.item(id) else { return }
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
            await apply(
                computing: { session in
                    guard let current = session.layout.item(id)?.size else { return nil }
                    let size = ItemSize(
                        width: newWidth ?? current.width, depth: newDepth ?? current.depth,
                        height: newHeight ?? current.height)
                    return .resize(itemID: id, size: size)
                }, to: target)
        }

        /// Adds a new floor item of `kind` (`ItemFactory`) at the room outline's centroid and selects it.
        func add(_ kind: FurnitureKind) async {
            guard let session else { return }
            let item = ItemFactory.item(
                kind: kind, at: session.room.room.outlinePolygon.centroid, in: session.layout)
            if case .applied = await apply(.place(item: item)) {
                selectedItemID = item.id
                focusCanvasAfterAdding()
            }
        }

        // MARK: Adding mounted items (decision 314)

        /// Adds a floor kind at the middle of the room, as before; a mounted kind waits for a click on the plan.
        func beginAdding(_ kind: FurnitureKind) async {
            guard ItemFactory.mountedKinds.contains(kind) else {
                pendingMountedKind = nil
                await add(kind)
                return
            }
            guard canChangeStyle, pieceSheet == nil, piecePicker == nil, !showsStyleGallery else { return }
            // The click it waits for is on the plan (decision 1643).
            hideRoom3D()
            pendingMountedKind = kind
        }

        /// Places the waiting kind where the click landed, through `.place`, and selects it; a refusal posts its
        /// notice and keeps waiting.
        func placePending(at roomPoint: Vec2) async {
            guard let kind = pendingMountedKind else { return }
            guard canChangeStyle, pieceSheet == nil, piecePicker == nil, !showsStyleGallery, let session else {
                cancelAdding()
                return
            }
            switch ItemFactory.mountedItem(kind: kind, at: roomPoint, in: session.layout, room: session.room) {
            case .failure(let refusal):
                notice = Notice(message: refusal.description)
            case .success(let item):
                pendingMountedKind = nil
                if case .applied = await apply(.place(item: item)) {
                    selectedItemID = item.id
                    focusCanvasAfterAdding(byPointer: true)
                }
            }
        }

        func cancelAdding() {
            pendingMountedKind = nil
        }
    }
#endif
