#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A house shared through an iCloud Drive folder (decision 754): the window learns of changes to the house's files
    /// from its `HouseChangeWatching`, and reads again what another Mac changed, once nothing of its own is in flight.
    extension StudioModel {
        /// The words shown when a room or layout was read again because another Mac changed it.
        nonisolated static let updatedFromAnotherMac = "Updated from another Mac."
        /// Added when this Mac's edit was refused because the other Mac's change came first.
        static let editNotSaved = "Your last edit wasn't saved, because the layout had changed on the other Mac."
        /// Under a room with conflict copies (decision 752).
        static let conflictCopyFound = "A copy from another Mac was found."

        /// Starts telling the window of changes in the house's folder through `watcher`, stopping any earlier one.
        func watchHouse(with watcher: any HouseChangeWatching) {
            houseWatcher?.stop()
            houseWatcher = watcher
            // Hidden copies of models that a crash left in the house (decision 1938).
            let catalog = pieceCatalog
            Task.detached(priority: .utility) { catalog.removeAbandonedCopies() }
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
            isDragging || queuedCommitCount > 0 || !pendingReleases.isEmpty || runTask != nil || isWritingHouse
                || isPresentingSheet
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
            var comparesOldLayout = false
            for change in changes {
                switch change {
                case .roomList:
                    roomListChanged()
                case .pieces:
                    // Read again without a notice: the window's own piece writes come back the same way. Where the pieces
                    // stand is in the rooms' files, not these (decision 2036).
                    reloadPieces(readingPlacements: false)
                    pieceConflictCopies = house.pieceConflictCopies()
                case .room(let slug):
                    if roomFilesChanged(slug) { updated = true }
                case .variant(let slug, let variant):
                    if variantChanged(slug, variant) { updated = true }
                    if comparisonDiffers(slug, variant) { comparesOldLayout = true }
                case .history(let slug):
                    // iCloud may bring the lines after the layout they are of (decision 1527).
                    if slug == selectedRoom { refreshHistory() }
                }
            }
            // Why the open room can't be read stays said over a layout of it that was.
            if updated, openRoomReadError == nil { showUpdatedNotice(afterRefusal: refused) }
            if comparesOldLayout { Task { await rebuildComparison() } }
        }

        /// Whether Compare All shows `variant` of the room `slug` as something other than its file holds, or is still
        /// building a table that may (decision 1969). A file that cannot be read leaves the table as it is.
        private func comparisonDiffers(_ slug: String, _ variant: String) -> Bool {
            guard mode == .compareAll, slug == selectedRoom, let openRoom,
                let onDisk = try? openRoom.store.layout(variant: variant)
            else { return false }
            return comparison == nil || comparisonLayouts[variant] != onDisk
        }

        private func roomListChanged() {
            // Another Mac's new rooms may come with its import records, which hold their floors (decision 900).
            reloadImports()
            let listed = rooms.map(\.id)
            reloadRooms()
            for gone in listed where !rooms.contains(where: { $0.id == gone }) {
                // As this Mac's own deletion does (decisions 1649 and 1651).
                settleProposals(ofRoom: gone)
                designBriefs[gone] = nil
                forgetInterview(gone)
                critiqueBriefs[gone] = nil
            }
            // A room the other Mac added may hold pieces, and one it deleted holds none (decision 2036).
            if rooms.map(\.id) != listed { readPlacements() }
            // `house.json` holds the name too: another Mac may have renamed the house (decision 1481).
            if let name = try? house.manifest().name, name != houseName {
                adoptHouseName(name)
                rememberRecentHouse()
            }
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
        /// from what the window holds; the window's own saves change neither, only `modifiedAt`. In another room, or in
        /// the import mode, only the sessions that differ from their files are dropped, to be read again when opened or
        /// when the import mode ends (decisions 1560 and 1561). An open room whose files cannot be read is kept as it is,
        /// with its sessions and their undo, and the reason said (decision 1966). Returns whether the room shown was read
        /// again.
        private func roomFilesChanged(_ slug: String) -> Bool {
            refreshConflictCopies(of: slug)
            if slug == openRoom?.slug { refreshUnlistedLayouts() }
            settleProposalsOfDeletedLayouts(inRoom: slug)
            if slug == selectedRoom, openRoomCannotBeRead() {
                reloadRoom(slug)
                return false
            }
            guard slug == selectedRoom, openRoom != nil, mode != .importing else {
                forgetChangedSessions(ofRoom: slug)
                reloadRoom(slug)
                refreshPlacements(ofRoom: slug)
                return false
            }
            if activeLayoutDiffersFromPlacements(ofRoom: slug) { refreshPlacements(ofRoom: slug) }
            // Another Mac's new name for a layout changes nothing else (decision 1865).
            if let titles = try? openRoom?.store.manifest().titles, titles != layoutTitles { layoutTitles = titles }
            guard openRoomChangedOnDisk else {
                // Readable again, and what the window holds: its row and the notice stop saying otherwise.
                let row = rooms.first { $0.id == slug }
                if row?.problem != nil {
                    reloadRoom(slug)
                    refreshPlacements(ofRoom: slug)
                } else if let name = try? openRoom?.store.manifest().name, name != row?.name {
                    // Another Mac's new name for the room changes nothing else (decision 2076).
                    reloadRoom(slug)
                }
                if notice?.message.hasPrefix(StudioModel.unreadRoomOpening(slug)) == true { notice = nil }
                if let activeVariant { anchoredLayoutChanged(room: slug, variant: activeVariant) }
                return false
            }
            readOpenRoomAgain()
            reloadRoom(slug)
            refreshPlacements(ofRoom: slug)
            return true
        }

        /// Why the open room or its list of layouts cannot be read from its files now; `nil` when both can.
        private var openRoomReadError: (any Error)? {
            guard let openRoom else { return nil }
            do {
                _ = try openRoom.store.room()
                _ = try openRoom.store.manifest()
                return nil
            } catch {
                return error
            }
        }

        /// How the notice about an open room whose files cannot be read begins.
        nonisolated static func unreadRoomOpening(_ slug: String) -> String {
            "The files of room '\(slug)' cannot be read, so it is shown as it was: "
        }

        /// Whether the open room's files cannot be read now, which a notice then says; the window keeps what it holds
        /// (decision 1966).
        func openRoomCannotBeRead() -> Bool {
            guard let slug = openRoom?.slug, let error = openRoomReadError else { return false }
            notice = Notice(StudioModel.unreadRoomOpening(slug), unread: error)
            return true
        }

        /// Whether the open room's active layout is another than the one its pieces' placements call active: another Mac
        /// recorded the layout it shows (decision 1641), which changes "In Living room" and nothing else here.
        private func activeLayoutDiffersFromPlacements(ofRoom slug: String) -> Bool {
            let placed = piecePlacements.values.joined().filter { $0.roomSlug == slug }
            guard !placed.isEmpty, let active = try? openRoom?.store.manifest().activeVariant else { return false }
            return placed.contains { $0.isActive != ($0.variant == active) }
        }

        /// Whether the open room's files hold another room or other layouts than the window does, or a session of it
        /// was opened in another room than the files hold.
        var openRoomChangedOnDisk: Bool {
            guard let openRoom else { return false }
            let room = try? openRoom.store.room()
            let names = (try? openRoom.store.manifest().variants.map(\.name)).map(Set.init)
            guard room == openRoom.room.room, variants.isEmpty || names == Set(variants.map(\.id)) else { return true }
            return sessions.contains { $0.key.hasPrefix("\(openRoom.slug)/") && $0.value.room.room != room }
        }

        /// Selects the open room again from its files, on the layout it was on; the sessions that still match their
        /// files keep their undo.
        func readOpenRoomAgain() {
            guard let slug = openRoom?.slug else { return }
            forgetChangedSessions(ofRoom: slug)
            selectRoom(slug)
        }

        /// Drops each session of the room `slug` whose room or layout is no longer what the files hold, so it is read
        /// again when next opened. A session whose files hold what it last saved keeps its undo: the change was the
        /// window's own write coming back, or was to another layout.
        private func forgetChangedSessions(ofRoom slug: String) {
            let store = try? house.store(forRoom: slug)
            let room = try? store?.room()
            for (key, session) in sessions where key.hasPrefix("\(slug)/") {
                if let store, let room, room == session.room.room,
                    (try? store.layout(variant: session.variant)) == session.persistedLayout
                {
                    continue
                }
                forgetSession(key)
                pendingReleases.removeAll { $0.key == key }
            }
            cardLayoutChanged(room: slug)
        }

        /// A variant's layout changed. The one shown is read again unless its file holds what this window last saved,
        /// which is its own write coming back. Another open variant of the room shown is scored again; a variant of
        /// another room is dropped on the same terms, to be read again when opened (decision 1561). Returns whether the
        /// layout shown was read again.
        private func variantChanged(_ slug: String, _ variant: String) -> Bool {
            refreshConflictCopies(of: slug)
            let key = StudioModel.key(slug, variant)
            guard slug == selectedRoom, let openRoom else {
                if let session = sessions[key], let store = try? house.store(forRoom: slug),
                    (try? store.layout(variant: variant)) == session.persistedLayout
                {
                    return false
                }
                forgetSession(key)
                cardLayoutChanged(room: slug, variant: variant)
                refreshPlacements(ofRoom: slug)
                return false
            }
            let onDisk = try? openRoom.store.layout(variant: variant)
            if let session = sessions[key], onDisk == session.persistedLayout { return false }
            refreshPlacements(ofRoom: slug)
            if variant == activeVariant {
                guard onDisk != nil else { return false }
                reloadActiveVariant()
                return true
            }
            defer { cardLayoutChanged(room: slug, variant: variant) }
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
            houseConflictCopies = house.conflictCopies()
            pieceConflictCopies = house.pieceConflictCopies()
        }

        private func refreshConflictCopies(of slug: String) {
            let copies = (try? house.conflictCopies(forRoom: slug)) ?? []
            conflictCopies[slug] = copies.isEmpty ? nil : copies
        }
    }

    /// Moving the house to another folder, or opening a house folder another Mac shares (decision 755).
    extension StudioModel {
        /// Whether File > Move House to Folder… and Open House Folder… are on: as Rename House is, with no edit or
        /// drag's release still landing, no designer or critique run and no request being read, and nothing being
        /// written into the house's pieces: a model being attached, a rug's image being stored, a piece being deleted or
        /// styles being judged, whose results would stay in the folder left (decision 1935). What a sheet holds, such as
        /// a capture not placed yet, would be lost with the window.
        var canSwitchHouse: Bool {
            canRenameHouse && queuedCommitCount == 0 && pendingReleases.isEmpty && runTask == nil
                && attachesUnderWay == 0 && rugImagesUnderWay == 0 && !isDeletingPiece && !isJudgingStyles
                && !isSheetUp()
                && askTask == nil && captureTask == nil && anchoredSession == nil && spoken.session == nil
                && generationLine.running.isEmpty
                && productPreview == nil && previewTasks.isEmpty
                && listingRows.allSatisfy {
                    if case .failed = $0.phase { true } else { false }
                }
        }

        /// What a window let go for another house stops (decision 755): its watcher, the waiting list's inbox watcher
        /// and the app's observers for it, and the files of a surface page the finish sheet read (decision 1190). Its
        /// session of hand edits ends (decision 1246).
        func tearDownForSwitch() {
            closeHandEdits()
            recordActiveLayout()
            stopWatchingHouse()
            removeRoom3DFolder()
            discardSurfaceRead()
            for id in attachRetries.keys { discardAttachRetry(of: id) }
            inboxWatcher?.stop()
            inboxWatcher = nil
            for observer in launchObservers { NotificationCenter.default.removeObserver(observer) }
            launchObservers = []
        }

        /// Copies the house into `url`, which must be empty, verified file by file, then remembers the folder on
        /// this Mac and opens the window over it. The old folder is left as it was. A refusal is a notice, and the
        /// window carries on over the old house.
        func moveHouse(to url: URL) async {
            guard canSwitchHouse else {
                notice = Notice(message: StudioModel.houseBusy)
                return
            }
            isMovingHouse = true
            defer {
                isMovingHouse = false
                isCopyingHouse = false
            }
            // The copy opens on the layout shown here (decision 1641).
            recordActiveLayout()
            await waitForActiveLayoutRecord()
            isCopyingHouse = true
            let watcher = houseWatcher
            stopWatchingHouse()
            let house = house
            let result = await Task.detached(priority: .userInitiated) { () -> Result<House, HouseMoveError> in
                Result { () throws(HouseMoveError) -> House in try HouseMove.move(house, to: url) }
            }.value
            switch result {
            case .success(let moved):
                let problem = await moveProductChoices(to: moved)
                nextWindowNotice = Notice(
                    message: [Self.houseMoved(to: moved.url), problem].compactMap { $0 }.joined(separator: " "))
                switchTo(moved, watcher: watcher)
            case .failure(let error):
                notice = Notice(message: error.description)
                if let watcher { watchHouse(with: watcher) }
            }
        }

        /// What the window over the moved house says: what to do on another Mac, and what is not in the house
        /// (decision 1939).
        static func houseMoved(to url: URL) -> String {
            "The house is now in \(shortPath(url)). On another Mac, choose File > Open House Folder…. Catalogs, saved "
                + "product models, ratings, style photos and the Tripo key stay on this Mac."
        }

        /// Keeps the pins and budgets chosen in this house under the folder name it has at `moved`, after every choice
        /// asked for before (decision 1937). The choices are in this Mac's own files, not in the house, so one that
        /// cannot be written does not undo the move: the old folder, opened again, still has it. Returns why, for the
        /// next window to say.
        private func moveProductChoices(to moved: House) async -> String? {
            let old = house.url.lastPathComponent
            let new = moved.url.lastPathComponent
            guard old != new, let store = suggestionStore, let rooms = try? moved.manifest().rooms else {
                return nil
            }
            // A catalog being indexed holds the files for as long as it takes.
            notice = Notice(
                message: "The house is in its new folder. Keeping your pinned products and budgets with it…")
            await writeChoice(.other, in: store) { store throws(SuggestionStoreError) in
                try store.moveChoices(fromHouse: old, to: new, rooms: rooms)
            } then: { model, result in
                guard case .failure(let error) = result else { return }
                model.choicesNotMoved =
                    "Some pinned products and budgets couldn't be kept with it: \(error.description)"
            }.value
            notice = nil
            defer { choicesNotMoved = nil }
            return choicesNotMoved
        }

        /// Opens the house in `url`, once iCloud has downloaded it, then remembers the folder on this Mac and opens
        /// the window over it. A folder that is not a house is refused with a notice.
        func openHouseFolder(_ url: URL) async {
            guard canSwitchHouse else {
                notice = Notice(message: StudioModel.houseBusy)
                return
            }
            isMovingHouse = true
            defer { isMovingHouse = false }
            notice = Notice(message: StudioModel.downloadingFromICloud)
            do throws(HouseError) {
                let opened = try await House.open(at: url, cloud: houseCloud, coordinator: house.coordinator)
                notice = nil
                let watcher = houseWatcher
                stopWatchingHouse()
                switchTo(opened, watcher: watcher)
            } catch {
                notice = Notice(message: error.description)
            }
        }

        /// Where Move House to Folder…'s panel starts: inside a new `House` folder in Drawing Room's iCloud Drive
        /// folder when the container is available, else the panel's default (decision 810).
        func moveHousePanelStart() async -> HouseFolderPanelStart {
            await HouseFolderPanelStart.resolve(appCloudContainer)
        }

        /// Why nothing that writes into the house starts while it is moved, or another is opened: it would land in the
        /// folder being left (decision 1935).
        static let houseMoving = "Wait until the house has been moved or opened, then try again."

        /// Whether a write into the house must not start because the house is being moved, said in a notice when so.
        func refusesWhileHouseMoves() -> Bool {
            if isMovingHouse { notice = Notice(message: StudioModel.houseMoving) }
            return isMovingHouse
        }

        static let houseBusy = "The house is being changed. Let it finish, then try again."
        static let downloadingFromICloud = "Downloading from iCloud…"

        private func switchTo(_ next: House, watcher: (any HouseChangeWatching)?, remember: Bool = true) {
            if remember {
                do {
                    try houseLocation?.choose(next.url)
                } catch {
                    notice = Notice(
                        message: "The house is in \(next.url.path), but this Mac couldn't remember it: "
                            + error.localizedDescription)
                    nextWindowNotice = notice
                }
            } else {
                houseLocation?.clear()
            }
            if let switchHouse {
                switchHouse(next)
            } else if let watcher {
                watchHouse(with: watcher)
            }
        }
    }

    /// File > Open Recent House (decision 812): the house folders opened on this Mac, and the house on this Mac.
    extension StudioModel {
        /// Whether the window shows the house on this Mac, which the list never holds.
        var showsThisMacsHouse: Bool {
            guard let thisMacsHouseURL else { return false }
            return RecentHouses.canonicalPath(thisMacsHouseURL) == RecentHouses.canonicalPath(house.url)
        }

        /// Whether `entry` is the house the window shows.
        func isCurrentHouse(_ entry: RecentHouse) -> Bool {
            guard let url = entry.url else { return false }
            return RecentHouses.canonicalPath(url) == RecentHouses.canonicalPath(house.url)
        }

        /// Reads the list again, so a folder found or lost since is shown as it is.
        func refreshRecentHouses() {
            recentHouseEntries = recentHouses?.entries ?? []
        }

        /// Puts the house the window shows first in the list, named as `house.json` names it, unless it is the house
        /// on this Mac. Run when a window opens over a house and after Rename House.
        func rememberRecentHouse() {
            guard let recentHouses, !showsThisMacsHouse else { return }
            try? recentHouses.add(house.url, name: houseName)
            refreshRecentHouses()
        }

        /// A recent house opened as Open House Folder… opens one: the same guards, the wait for iCloud, the refusal.
        func openRecentHouse(_ entry: RecentHouse) async {
            guard let url = entry.url else {
                notice = Notice(message: "\(entry.path): \(entry.unavailableReason ?? RecentHouse.folderMissing)")
                refreshRecentHouses()
                return
            }
            await openHouseFolder(url)
        }

        /// The menu's name for the house on this Mac. Not "This Mac's House", which reads as the shared house as this Mac
        /// has it (decision 1939).
        static let thisMacsHouseTitle = "The House Kept Only on This Mac"

        /// What opening the house at `url`, the house on this Mac, leads to while the owner's is in a folder.
        static func separateHouse(at url: URL) -> String {
            "The house kept only on this Mac is a separate one, in \(shortPath(url)). After Move House, it is the old copy, "
                + "or an empty house if you deleted that. Your house stays where you moved it."
        }

        /// The tooltip of `thisMacsHouseTitle`: only where it is while the window shows it.
        var thisMacsHouseHelp: String {
            guard let thisMacsHouseURL else { return "" }
            return showsThisMacsHouse
                ? Self.shortPath(thisMacsHouseURL) : Self.separateHouse(at: thisMacsHouseURL)
        }

        /// `url`'s path with the home folder as `~`.
        static func shortPath(_ url: URL) -> String { (url.path as NSString).abbreviatingWithTildeInPath }

        /// `thisMacsHouseTitle`: the house on this Mac opened, made on first use as a plain launch makes it, and the
        /// chosen folder forgotten, so a launch opens it again.
        func openThisMacsHouse() async {
            guard let url = thisMacsHouseURL else { return }
            guard canSwitchHouse else {
                notice = Notice(message: StudioModel.houseBusy)
                return
            }
            isMovingHouse = true
            defer { isMovingHouse = false }
            let coordinator = house.coordinator
            let result = await Task.detached(priority: .userInitiated) { () -> Result<House, HouseError> in
                Result { () throws(HouseError) -> House in
                    try House.openOrCreate(at: url, name: "My House", coordinator: coordinator)
                }
            }.value
            switch result {
            case .success(let opened):
                let watcher = houseWatcher
                stopWatchingHouse()
                switchTo(opened, watcher: watcher, remember: false)
            case .failure(let error):
                notice = Notice(message: error.description)
            }
        }

        /// Clear Menu: the list emptied; the house shown and the folder chosen on this Mac stay.
        func clearRecentHouses() {
            recentHouses?.clear()
            refreshRecentHouses()
        }
    }
#endif
