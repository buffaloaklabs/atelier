#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The layout a room's manifest calls active follows the one the window shows, so a new launch, and the phone, open
    /// the layout last on screen (decision 1641).
    extension StudioModel {
        /// How long a layout is on screen before it is recorded, so clicking through the layouts writes nothing.
        static let activeLayoutDelay = Duration.seconds(3)

        /// The layout shown changed: it is recorded once it has been on screen for `activeLayoutDelay`, or when the
        /// room is left, the import mode entered or the app quit before that. The layout already on screen shown again,
        /// as when the room is read again for another Mac's change, was not chosen anew, so it is not recorded over the
        /// one the other Mac shows.
        func activeLayoutShown() {
            guard recordsActiveLayout, let target = activeTarget, target != chosenLayout else { return }
            chosenLayout = target
            unrecordedLayout = target
            activeLayoutTimer?.cancel()
            let delay = activeLayoutDelay
            activeLayoutTimer = Task { [weak self] in
                try? await Task.sleep(for: delay)
                // Nothing is written into a house being copied (decision 755).
                while self?.isMovingHouse == true, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(200)) }
                guard !Task.isCancelled else { return }
                self?.recordActiveLayout()
            }
        }

        /// The layout shown needs no recording: it is recorded, being recorded, or was the room's active one already.
        func forgetUnrecordedLayout() {
            activeLayoutTimer?.cancel()
            activeLayoutTimer = nil
            unrecordedLayout = nil
        }

        /// Records the layout shown, if it is not recorded yet, off the main actor. A failure says nothing: the room
        /// then opens on the layout recorded before.
        func recordActiveLayout() {
            guard let target = unrecordedLayout else { return }
            forgetUnrecordedLayout()
            let house = house
            let previous = activeLayoutRecord
            layoutBeingRecorded = target
            activeLayoutRecord = Task { [weak self] in
                await previous?.value
                let recorded = await Task.detached(priority: .utility) {
                    StudioModel.recordActive(target, in: house)
                }.value
                guard let self else { return }
                if self.layoutBeingRecorded == target { self.layoutBeingRecorded = nil }
                if recorded { self.activeLayoutRecorded(target) }
            }
        }

        /// Whether the open sessions of the room `slug`, which is not on screen, still stand on its files: the room and
        /// the layouts' names are as they were. Another Mac recording the layout it shows changes neither, and nor does
        /// this window's own record when the watcher reports it, so the sessions keep their undo.
        func sessionsStand(ofRoom slug: String) -> Bool {
            let open = sessions.filter { $0.key.hasPrefix(StudioModel.key(slug, "")) }
            guard !open.isEmpty else { return true }
            guard let store = try? house.store(forRoom: slug), let room = try? store.room(),
                let names = try? store.manifest().variants.map(\.name)
            else { return false }
            return open.values.allSatisfy { $0.room.room == room && names.contains($0.variant) }
        }

        /// Returns once every record asked for has been written.
        func waitForActiveLayoutRecord() async {
            while let task = activeLayoutRecord {
                await task.value
                if activeLayoutRecord == task { return }
            }
        }

        /// Records the layout shown as the app quits, holding the quit for at most `bound`.
        func recordActiveLayoutBeforeQuitting(bound: DispatchTimeInterval = .seconds(2)) {
            guard let target = unrecordedLayout ?? layoutBeingRecorded else { return }
            forgetUnrecordedLayout()
            let house = house
            let done = DispatchSemaphore(value: 0)
            DispatchQueue.global(qos: .userInitiated).async {
                _ = StudioModel.recordActive(target, in: house)
                done.signal()
            }
            _ = done.wait(timeout: .now() + bound)
        }

        nonisolated private static func recordActive(_ target: CommitTarget, in house: House) -> Bool {
            guard let store = try? house.store(forRoom: target.room) else { return false }
            return (try? store.setActiveVariant(target.variant)) != nil
        }

        /// The pieces' placements in the sidebar tell the active layout's from the rest.
        func activeLayoutRecorded(_ target: CommitTarget) {
            piecePlacements = piecePlacements.mapValues { list in
                let marked = list.map { placement in
                    var placement = placement
                    if placement.roomSlug == target.room { placement.isActive = placement.variant == target.variant }
                    return placement
                }
                return marked.filter(\.isActive) + marked.filter { !$0.isActive }
            }
        }

        /// Why the layout `name` cannot be deleted now, for Delete Layout…'s help; `nil` when it can.
        func deletionBlock(ofVariant name: String) -> String? {
            if variants.count < 2 { return "A room keeps at least one layout." }
            return name == activeVariant ? "This layout is open. Open another one to delete it." : nil
        }
    }
#endif
