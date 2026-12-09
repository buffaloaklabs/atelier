#if os(macOS)
    import AtelierStudio
    import Foundation

    /// Renaming the house (decision 417): File > Rename House… or a double click on the sidebar's HOUSE heading opens a
    /// sheet with the name, and Rename writes it to `house.json`.
    extension StudioModel {
        /// Whether Rename House can open: no other sheet is up, no drag is under way and no design run is working.
        var canRenameHouse: Bool {
            houseRename == nil && !isDragging && repairProposal == nil && improvementProposal == nil
                && piecePicker == nil && pieceSheet == nil && !showsStyleGallery && sendState == nil
                && designerSheet == nil && critiqueSheet == nil && !showsModelCalls && !showsCritiqueResult
                && (designRun.map(\.isFinished) ?? true)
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
