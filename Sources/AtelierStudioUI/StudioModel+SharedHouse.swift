#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A house shared through an iCloud Drive folder (decision 754): the window learns of changes to the house's files
    /// from its `HouseChangeWatching`, and reads again what another Mac changed, once nothing of its own is in flight.
    extension StudioModel {
        /// The words shown when a room or layout was read again because another Mac changed it.
        static let updatedFromAnotherMac = "Updated from another Mac."
        /// Added when this Mac's edit was refused because the other Mac's change came first.
        static let editNotSaved = "Your last edit wasn't saved, because the layout had changed on the other Mac."
        /// Under a room with conflict copies (decision 752).
        static let conflictCopyFound = "A copy from another Mac was found."

        /// Starts telling the window of changes in the house's folder through `watcher`, stopping any earlier one.
        func watchHouse(with watcher: any HouseChangeWatching) {
            houseWatcher?.stop()
            houseWatcher = watcher
            watcher.start { [weak self] change in
                Task { @MainActor in self?.houseChanged(change) }
            }
        }

        func stopWatchingHouse() {
            houseWatcher?.stop()
            houseWatcher = nil
            houseChangeTask?.cancel()
            houseChangeTask = nil
            pendingHouseChanges = []
        }

        /// Whether a change must wait: during a drag, while a commit or a drag's release is landing, and while a
        /// designer or critique run writes layouts, so nothing is read again under the person's hand and the window's
        /// own writes in flight are never taken for another Mac's.
        var houseChangesWait: Bool {
            isDragging || queuedCommitCount > 0 || !pendingReleases.isEmpty || runTask != nil
        }

        /// A change to the house's files: applied at once when nothing is in flight, else when the window is idle.
        func houseChanged(_ change: HouseChange) {
            if !pendingHouseChanges.contains(change) { pendingHouseChanges.append(change) }
            guard houseChangeTask == nil else { return }
            guard houseChangesWait else {
                applyHouseChanges()
                return
            }
            houseChangeTask = Task { [weak self] in
                while let model = self, model.houseChangesWait, !Task.isCancelled {
                    if model.queuedCommitCount > 0 {
                        await model.waitForQueuedCommits()
                    } else {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.houseChangeTask = nil
                self.applyHouseChanges()
            }
        }

        /// Returns once the changes waiting have been applied; for tests.
        func waitForHouseChanges() async {
            while let task = houseChangeTask { await task.value }
        }

        private func applyHouseChanges() {
            let changes = pendingHouseChanges
            pendingHouseChanges = []
            let refused = notice?.offersReload == true
            var updated = false
            for change in changes {
                switch change {
                case .roomList:
                    roomListChanged()
                case .room(let slug):
                    if roomFilesChanged(slug) { updated = true }
                case .variant(let slug, let variant):
                    if variantChanged(slug, variant) { updated = true }
                }
            }
            if updated { showUpdatedNotice(afterRefusal: refused) }
        }

        private func roomListChanged() {
            reloadRooms()
            guard let selectedRoom, !rooms.contains(where: { $0.id == selectedRoom }) else { return }
            // Another Mac deleted the room shown.
            forgetRoom(selectedRoom)
            if let next = rooms.first(where: { $0.problem == nil }) {
                selectRoom(next.id)
            } else {
                clearRoomSelection()
            }
        }

        /// The room's own files changed. The selected room is read again when its room or its list of layouts differs
        /// from what the window holds; the window's own saves change neither, only `modifiedAt`. Another room's
        /// sessions are dropped, so it is read again when opened. Returns whether the room shown was read again.
        private func roomFilesChanged(_ slug: String) -> Bool {
            refreshConflictCopies(of: slug)
            guard slug == selectedRoom, let openRoom, mode != .importing else {
                forgetSessions(ofRoom: slug)
                reloadRooms()
                return false
            }
            let store = openRoom.store
            let room = try? store.room()
            let names = (try? store.manifest().variants.map(\.name)).map(Set.init)
            let roomSame = room == openRoom.room.room
            let namesSame = variants.isEmpty || names == Set(variants.map(\.id))
            guard !(roomSame && namesSame) else { return false }
            forgetSessions(ofRoom: slug)
            selectRoom(slug)
            reloadRooms()
            return true
        }

        /// A variant's layout changed. The one shown is read again unless its file holds what this window last saved,
        /// which is its own write coming back. Another open variant of the room shown is scored again; a variant of
        /// another room is dropped, to be read again when opened. Returns whether the layout shown was read again.
        private func variantChanged(_ slug: String, _ variant: String) -> Bool {
            refreshConflictCopies(of: slug)
            let key = StudioModel.key(slug, variant)
            guard slug == selectedRoom, let openRoom else {
                forgetSession(key)
                return false
            }
            let onDisk = try? openRoom.store.layout(variant: variant)
            if let session = sessions[key], onDisk == session.persistedLayout { return false }
            if variant == activeVariant {
                guard onDisk != nil else { return false }
                reloadActiveVariant()
                return true
            }
            guard let fresh = try? openSession(variant, in: openRoom) else {
                forgetSession(key)
                return false
            }
            if sessions[key] != nil {
                forgetSession(key)
                if referenceVariant == variant { sessions[key] = fresh }
            }
            updateEntry(from: fresh, room: slug)
            return false
        }

        /// "Updated from another Mac.", taken down after a few seconds unless something else was said meanwhile; with
        /// the refused edit named, and left up, when this Mac's last edit was refused for the change.
        private func showUpdatedNotice(afterRefusal refused: Bool) {
            houseUpdateNoticeTask?.cancel()
            let shown = Notice(
                message: refused
                    ? "\(StudioModel.updatedFromAnotherMac) \(StudioModel.editNotSaved)"
                    : StudioModel.updatedFromAnotherMac)
            notice = shown
            guard !refused else { return }
            houseUpdateNoticeTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, self.notice == shown else { return }
                self.notice = nil
            }
        }

        /// Reads every listed room's conflict copies again.
        func refreshConflictCopies() {
            var found: [String: [URL]] = [:]
            for room in rooms {
                let copies = (try? house.conflictCopies(forRoom: room.id)) ?? []
                if !copies.isEmpty { found[room.id] = copies }
            }
            conflictCopies = found
        }

        private func refreshConflictCopies(of slug: String) {
            let copies = (try? house.conflictCopies(forRoom: slug)) ?? []
            conflictCopies[slug] = copies.isEmpty ? nil : copies
        }
    }
#endif
