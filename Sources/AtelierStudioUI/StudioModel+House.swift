#if os(macOS)
    import AtelierStudio
    import Foundation

    /// Renaming the house (decision 417): File > Rename House… or a double click on the sidebar's HOUSE heading opens a
    /// sheet with the name, and Rename writes it to `house.json`.
    extension StudioModel {
        /// Whether Rename House can open: no other sheet is up, no drag is under way, no design run is working and
        /// nothing else is writing the house (decision 418).
        var canRenameHouse: Bool {
            houseRename == nil && !isWritingHouse && !isDragging && repairProposal == nil && improvementProposal == nil
                && piecePicker == nil && pieceSheet == nil && !showsStyleGallery && sendState == nil
                && designerSheet == nil && critiqueSheet == nil && !showsModelCalls && !showsCritiqueResult
                && (designRun.map(\.isFinished) ?? true)
        }

        /// Whether a write that reaches the house is under way: an import being read, a found room being added or an
        /// answer written, or a rename. `house.json` has no lock, so its writers in the app never overlap (decision 418).
        var isWritingHouse: Bool {
            isAnswering || isReadingImport || isRenamingHouse
        }

        func openRenameHouse() {
            guard canRenameHouse else { return }
            houseRename = houseName
        }

        func dismissRenameHouse() {
            houseRename = nil
        }

        /// Writes `name` to the house off the main actor and closes the sheet with the window's title updated, or
        /// leaves the sheet up with a notice when the house refuses it. Returns whether the name was written.
        @discardableResult
        func renameHouse(to name: String) async -> Bool {
            // One write at a time: a second Return, or an Add to House under way, waits (decision 418).
            guard !isWritingHouse else { return false }
            isRenamingHouse = true
            defer { isRenamingHouse = false }
            let house = house
            let result = await Task.detached(priority: .userInitiated) { () -> Result<String, HouseError> in
                Result { () throws(HouseError) -> String in try house.rename(to: name) }
            }.value
            switch result {
            case .success(let written):
                houseName = written
                houseRename = nil
                return true
            case .failure(let error):
                notice = Notice(message: error.description)
                return false
            }
        }
    }
#endif
