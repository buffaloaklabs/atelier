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
                && closetAttachRequest == nil && closetSheet == nil
        }

        /// Whether a write that reaches the house is under way: an import being read, a found room being added or an
        /// answer written, a rename, a room being deleted (decision 724), a room's finishes (decision 767), or a
        /// room's coverings (decision 888). Its writers in the app never overlap (decision 418), so a second write is
        /// refused rather than queued; `house.json`'s lock (decision 472) keeps writers in other processes apart.
        var isWritingHouse: Bool {
            isAnswering || isReadingImport || isRenamingHouse || isDeletingRoom || isMovingHouse || isWritingFinishes
                || isWritingCoverings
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
                houseRenameError = error.description
                return false
            }
        }
    }
#endif
