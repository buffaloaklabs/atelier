#if os(macOS)
    import AtelierStudio
    import Foundation

    /// Draws the sheet up now shrinking into an import's row, and says when the row should light up (decision 700).
    @MainActor
    protocol ImportSheetShrinking: AnyObject {
        /// Takes the picture of the sheet up now, at once, before it goes down, then moves it into row `rowID`'s
        /// place in the sidebar; calls `landed` when the row should be highlighted.
        func shrinkSheet(into rowID: UUID, then landed: @escaping @MainActor () -> Void)
    }

    extension StudioModel {
        /// Called while a sheet over row `id` is still up, just before it goes down: when the import goes on in its row,
        /// the sheet shrinks into the row and the row is highlighted (decisions 700 to 703). A stopped or finished
        /// import has no row to land on, and nothing moves.
        func importSheetWentDown(_ dismissal: ImportShrink.Dismissal, row id: UUID?) {
            guard dismissal.shrinksIntoRow, let id, listingRow(id) != nil else { return }
            if let shrinker = importSheetShrinker {
                shrinker.shrinkSheet(into: id) { [weak self] in self?.highlightImportRow(id) }
            } else {
                highlightImportRow(id)
            }
        }

        /// Highlights row `id` for `ImportShrink.highlightDuration`, then lets it go, unless another row took it.
        func highlightImportRow(_ id: UUID) {
            importHighlightTask?.cancel()
            highlightedImportRowID = id
            importHighlightTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(ImportShrink.highlightDuration))
                guard !Task.isCancelled, let self, self.highlightedImportRowID == id else { return }
                self.highlightedImportRowID = nil
            }
        }
    }
#endif
