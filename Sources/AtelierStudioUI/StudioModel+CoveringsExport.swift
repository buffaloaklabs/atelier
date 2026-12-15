#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Layout > Export Proposed Coverings (decision 898).
    extension StudioModel {
        /// Whether Export Proposed Coverings may run: a layout is open, it proposes coverings, and a data directory is
        /// set.
        var canExportCoverings: Bool {
            coveringsExportDirectory != nil && session?.layout.proposedCoverings?.isEmpty == false
                && !isAnySheetOpen
        }

        /// Layout > Export Proposed Coverings (decision 898): the active layout's proposed coverings, by MagicPlan uid,
        /// written to `exports/coverings/<room>-<variant>.json` in the data directory. Says where in `notice`, with
        /// Show in Finder, and names each proposal left out for want of a uid.
        func exportProposedCoverings() async {
            guard canExportCoverings, let session, let selectedRoom, let directory = coveringsExportDirectory else {
                return
            }
            let room = session.room.room
            let layout = session.layout
            let variant = session.variant
            guard let export = CoveringsExport.make(room: room, layout: layout, variant: variant) else { return }
            let url = CoveringsExport.fileURL(dataDirectory: directory, roomSlug: selectedRoom, variant: variant)
            let result = await Task.detached(priority: .userInitiated) {
                Result { try export.write(to: url) }
            }.value
            switch result {
            case .success:
                var words =
                    "Exported \(export.openings.count) covering\(export.openings.count == 1 ? "" : "s") to "
                    + "\(url.lastPathComponent)."
                let conflicts = export.openings.filter {
                    !$0.covering.conflicts.isEmpty || $0.over?.conflicts.isEmpty == false
                }.count
                if conflicts > 0 {
                    words += " \(conflicts) would run into a neighboring opening or a wall's end."
                }
                if !export.unplaced.isEmpty {
                    words += " \(export.unplaced.count) left out for want of a MagicPlan ID."
                }
                notice = Notice(message: words, revealedFile: url)
            case .failure(let error):
                notice = Notice(message: "The coverings could not be exported: \(error.localizedDescription)")
            }
        }
    }
#endif
