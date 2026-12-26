#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Adding a layout by hand, a copy of one of the room's or an empty one (decision 1863).
    extension StudioModel {
        /// The New Layout sheet: the room it was opened over, the layout it proposes to copy, and its save.
        struct NewLayoutSheetState: Equatable {
            var room: String
            var source: String?
            var isSaving = false
            var error: String?
        }

        /// Whether New Layout can open: a layout of the room can be chosen and nothing else holds the window.
        var canAddLayout: Bool {
            canChooseLayout && newLayout == nil && sheetBlock(besides: nil) == nil && !isPresentingSheet
                && !isWritingHouse
        }

        /// Opens the sheet to copy `source`, the layout shown by default.
        func openNewLayout(copying source: String? = nil) {
            guard canAddLayout, let selectedRoom else { return }
            newLayout = NewLayoutSheetState(room: selectedRoom, source: source ?? activeVariant)
        }

        func dismissNewLayout() {
            guard newLayout?.isSaving != true else { return }
            newLayout = nil
        }

        /// Adds the layout `name`, a copy of `source` or empty with none, and opens it. Waits first for the edits
        /// queued, so the copy has them. A failure keeps the sheet up with the reason. Returns whether it was added.
        @discardableResult
        func addLayout(named name: String, copying source: String?) async -> Bool {
            let name = LayoutNaming.trimmed(name)
            guard let sheet = newLayout, !sheet.isSaving, !name.isEmpty, let openRoom, openRoom.slug == sheet.room
            else { return false }
            if let problem = LayoutNaming.problem(with: name, taken: variants.map(\.id)) {
                newLayout?.error = problem
                return false
            }
            newLayout?.isSaving = true
            newLayout?.error = nil
            await waitForQueuedCommits()
            let store = openRoom.store
            let failure = await Task.detached(priority: .userInitiated) { () -> ProjectStoreError? in
                do throws(ProjectStoreError) {
                    try store.addVariant(named: name, copying: source)
                    return nil
                } catch {
                    return error
                }
            }.value
            newLayout?.isSaving = false
            if let failure {
                if case .variantExists = failure {
                    newLayout?.error = LayoutNaming.problem(with: name, taken: [name])
                } else {
                    newLayout?.error = "The layout could not be saved: \(failure.description)"
                }
                return false
            }
            newLayout = nil
            await addSavedVariant(name, room: sheet.room)
            if selectedRoom == sheet.room { selectVariant(name) }
            return true
        }
    }
#endif
