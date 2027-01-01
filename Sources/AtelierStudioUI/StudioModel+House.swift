#if os(macOS)
    import AtelierStudio
    import Foundation

    /// Renaming the house (decision 417): File > Rename House… or a double click on the sidebar's HOUSE heading opens a
    /// sheet with the name, and Rename writes it to `house.json`.
    extension StudioModel {
        /// Whether Rename House can open: no other sheet or confirmation is up, no drag is under way, no design run is
        /// working, nothing else is writing the house (decision 418), and the window is not in the import mode, whose
        /// Add sheet the view keeps to itself (the review's M3).
        var canRenameHouse: Bool {
            houseRename == nil && !isWritingHouse && mode != .importing && pendingVariantDeletion == nil
                && pendingRoomDeletion == nil && !isDragging
                && repairProposal == nil && improvementProposal == nil
                && piecePicker == nil && pieceSheet == nil && !showsStyleGallery && sendState == nil
                && designerSheet == nil && critiqueSheet == nil && !showsModelCalls && !showsCritiqueResult
                && (designRun.map(\.isFinished) ?? true) && finishSheet == nil && coveringSheet == nil
                && closetAttachRequest == nil && foundClosetRequest == nil
                && closetSheet == nil && builtInSheet == nil && !showsLayoutSheet && roomAbout == nil
        }

        /// Whether a write that reaches the house is under way: an import being read, a found room being added or an
        /// answer written, a rename, a room being deleted (decision 724), a room's finishes (decision 767), or a
        /// room's coverings (decision 888). Its writers in the app never overlap (decision 418), so a second write is
        /// refused rather than queued; `house.json`'s lock (decision 472) keeps writers in other processes apart.
        var isWritingHouse: Bool {
            isAnswering || isReadingImport || isRenamingHouse || isDeletingRoom || isMovingHouse || isWritingFinishes
                || isWritingCoverings || isWritingRoomAbout || newLayout?.isSaving == true
                || layoutRename?.isSaving == true
        }

        /// What the window is still writing into the house, or of the owner's choices of products, in the words a quit
        /// says it with; `nil` for nothing. Opening another house downloads and writes nothing, so it is not one
        /// (decision 1565).
        var houseWriteUnderWay: String? {
            if queuedCommitCount > 0 || !pendingReleases.isEmpty { return "your last edit" }
            if isWritingFinishes { return "the room's finish" }
            if isWritingCoverings { return "the room's window covering" }
            if roomAbout?.isSaving == true { return "what you wrote about the room" }
            if finishSheet?.isSaving == true { return "your finish" }
            if coveringSheet?.isSaving == true { return "your window covering" }
            if newLayout?.isSaving == true { return "the new layout" }
            if layoutRename?.isSaving == true { return "the layout's new name" }
            if isAnswering { return "your change to the room" }
            if isReadingImport { return "the import" }
            if isRenamingHouse { return "the house's new name" }
            if isDeletingRoom || isDeletingPiece { return "what you deleted" }
            if isCopyingHouse { return "the house's move" }
            if pieceSheet?.isSaving == true { return "the piece's changes" }
            if attachesUnderWay > 0 { return "the piece's model" }
            if productPreview?.phase == .keeping { return "the products you kept" }
            // Not in the house but in the suggestion index's files, and as easily lost (decision 1761).
            if !pendingChoices.isEmpty { return "your last choice of products" }
            return nil
        }

        /// Whether a quit waits for the house's own writes: one is under way, and no quit has given up on it.
        var quitWaitsForHouse: Bool { houseWriteUnderWay != nil && !quitsWithoutWaiting }

        /// Returns `true` once nothing is being written into the house, or at once when an earlier quit gave up
        /// waiting; `false` after `bound`, with a notice naming what is still being written, so a file that never
        /// answers cannot hold the app open for good: the next quit does not wait (decision 1565). A wait of more than
        /// a second says what it is for. `false` too when the finish or covering sheet was saving and its save was not
        /// written: the sheet is up with what was typed and why, which quitting would lose (decision 1851).
        func finishHouseWrites<C: Clock>(bound: Duration, clock: C) async -> Bool where C.Duration == Duration {
            let start = clock.now
            var saysWhy = false
            let saving = savingSheet
            while quitWaitsForHouse, let writing = houseWriteUnderWay {
                let waited = start.duration(to: clock.now)
                guard waited < bound else {
                    quitsWithoutWaiting = true
                    notice = Notice(message: StudioModel.quitGaveUp(writing))
                    Task { [weak self] in
                        while let model = self, model.houseWriteUnderWay != nil {
                            try? await Task.sleep(for: .milliseconds(500))
                        }
                        self?.quitsWithoutWaiting = false
                    }
                    return false
                }
                if !saysWhy, waited > .seconds(1) {
                    saysWhy = true
                    notice = Notice(message: "Drawing Room will quit once \(writing) has been saved.")
                }
                try? await clock.sleep(for: .milliseconds(20))
            }
            guard let saving, !quitsWithoutWaiting, finishSheet?.id == saving || coveringSheet?.id == saving else {
                return true
            }
            if saysWhy { notice = nil }
            return false
        }

        /// The finish or covering sheet whose save is under way.
        private var savingSheet: UUID? {
            if let sheet = finishSheet, sheet.isSaving { return sheet.id }
            if let sheet = coveringSheet, sheet.isSaving { return sheet.id }
            return nil
        }

        static func quitGaveUp(_ writing: String) -> String {
            "Drawing Room did not quit, because \(writing) is still being saved. Quit again to quit without waiting; "
                + "it may then be lost."
        }

        /// Why Rename House is off, for its tooltip, when the reason is not plain from the window: the import mode,
        /// whose Add sheet the import view keeps to itself (the blueprint review's N2; decision 473). `nil` otherwise.
        var renameHouseUnavailableReason: String? {
            mode == .importing ? StudioModel.renameHouseInImportReason : nil
        }

        static let renameHouseInImportReason = "Leave the import to rename the house."

        func openRenameHouse() {
            guard canRenameHouse else { return }
            houseRenameError = nil
            houseRename = houseName
        }

        func dismissRenameHouse() {
            houseRenameError = nil
            houseRename = nil
        }

        /// Writes `name` to the house off the main actor and closes the sheet with the window's title updated, or
        /// leaves the sheet up with the reason in it when the house refuses it. Returns whether the name was written.
        @discardableResult
        func renameHouse(to name: String) async -> Bool {
            // One write at a time: an Add to House or an answer under way waits (decision 418). A second Return while
            // this rename writes returns quietly, so the sheet does not flash a refusal before it closes (decision 473).
            if isRenamingHouse { return false }
            guard !isWritingHouse else {
                houseRenameError = "The house is being written; rename it again in a moment."
                return false
            }
            isRenamingHouse = true
            defer { isRenamingHouse = false }
            let house = house
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, HouseError> in
                Result { () throws(HouseError) -> String in try house.rename(to: name) }
            }.value
            switch result {
            case .success(let written):
                adoptHouseName(written)
                houseRenameError = nil
                houseRename = nil
                rememberRecentHouse()
                return true
            case .failure(let error):
                // In the sheet, which covers the inspector's notices (the review's M2).
                houseRenameError = Notice.words(saving: error)
                return false
            }
        }
    }
#endif
