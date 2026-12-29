#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Bringing back a deleted layout (decisions 2093 to 2095): Undo on the notice its deletion leaves, and Restore a
    /// Deleted Layout… for a file put back from the Trash.
    extension StudioModel {
        /// A layout this launch deleted, which the notice's Undo brings back.
        struct LayoutDeletion: Equatable, Sendable {
            var room: String
            var removed: RemovedVariant
        }

        /// The Restore a Deleted Layout sheet: the room it was opened over, the file chosen, and its save.
        struct LayoutRestoreState: Equatable {
            var room: String
            var selection: String
            var isSaving = false
            var error: String?
        }

        static let noLayoutTrashMessage = "Layouts can't be moved to the Trash here, so nothing was deleted."

        /// Whether the room has a layout file to restore and the sheet can open.
        var canRestoreLayout: Bool { !unlistedLayouts.layouts.isEmpty && canAddLayout }

        /// Reads the open room's folder again, off the main actor, for layouts to restore: when a room opens, when the
        /// app comes to the front, and after another Mac or this window changed the room's files.
        func refreshUnlistedLayouts() {
            unlistedLayoutsTask?.cancel()
            guard let openRoom else {
                unlistedLayouts = UnlistedLayouts()
                return
            }
            let (store, slug) = (openRoom.store, openRoom.slug)
            unlistedLayoutsTask = Task {
                let found = await Task.detached(priority: .utility) { try? store.unlistedLayouts() }.value
                guard !Task.isCancelled, self.openRoom?.slug == slug else { return }
                let layouts = found ?? UnlistedLayouts()
                if unlistedLayouts != layouts { unlistedLayouts = layouts }
            }
        }

        /// Returns once the layouts to restore have been read; for tests and launches.
        func waitForUnlistedLayouts() async {
            while let task = unlistedLayoutsTask {
                await task.value
                if unlistedLayoutsTask == task { return }
            }
        }

        func openRestoreLayout() {
            guard canRestoreLayout, let selectedRoom, let first = unlistedLayouts.layouts.first else { return }
            layoutRestore = LayoutRestoreState(room: selectedRoom, selection: first.id)
        }

        func dismissRestoreLayout() {
            guard layoutRestore?.isSaving != true else { return }
            layoutRestore = nil
        }

        /// Lists the sheet's chosen layout again and opens it. A failure keeps the sheet up with the reason and its list
        /// read again. Returns whether it was restored.
        @discardableResult
        func restoreLayout() async -> Bool {
            guard let sheet = layoutRestore, !sheet.isSaving, let openRoom, openRoom.slug == sheet.room,
                let chosen = unlistedLayouts.layouts.first(where: { $0.id == sheet.selection }),
                !refusesWhileHouseMoves()
            else { return false }
            layoutRestore?.isSaving = true
            layoutRestore?.error = nil
            let store = openRoom.store
            let file = chosen.info.file
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(ProjectStoreError) in try store.restoreVariant(file: file) }
            }.value
            layoutRestore?.isSaving = false
            switch result {
            case .success(let info):
                layoutRestore = nil
                recordRestoration(of: chosen.info.name, as: info.name, room: openRoom.slug)
                await layoutRestored(info, in: openRoom)
                return true
            case .failure(let error):
                layoutRestore?.error = Notice.words(saving: error)
                refreshUnlistedLayouts()
                return false
            }
        }

        /// Whether the notice's Undo can run: nothing else holds the window.
        var canUndoLayoutDeletion: Bool { !isUndoingLayoutDeletion && canAddLayout }

        /// The notice's Undo: brings back the layout `deletion` removed, from the Trash, else from what the window kept
        /// of it, and opens it when its room is open. A failure says so and keeps Undo.
        func undoLayoutDeletion(_ deletion: LayoutDeletion) async {
            guard canUndoLayoutDeletion, !refusesWhileHouseMoves() else { return }
            isUndoingLayoutDeletion = true
            defer { isUndoingLayoutDeletion = false }
            let house = house
            let result = await Task.detached(priority: .userInitiated) { () -> Result<VariantInfo, any Error> in
                Result { try house.store(forRoom: deletion.room).restoreVariant(deletion.removed) }
            }.value
            switch result {
            case .success(let info):
                if notice?.undoes == deletion { notice = nil }
                recordRestoration(of: deletion.removed.info.name, as: info.name, room: deletion.room)
                guard let openRoom, openRoom.slug == deletion.room else { return }
                await layoutRestored(info, in: openRoom)
            case .failure(let error):
                let name = deletion.removed.info.displayName
                var failed = Notice(message: LayoutDeletionText.notBroughtBack(name, why: Notice.words(saving: error)))
                failed.undoes = deletion
                notice = failed
            }
        }

        /// The layout listed as `info` is in the room again: in the strip under what it is called, and open.
        private func layoutRestored(_ info: VariantInfo, in open: OpenRoom) async {
            if openRoom?.slug == open.slug, let titles = try? open.store.manifest().titles { layoutTitles = titles }
            refreshUnlistedLayouts()
            await addSavedVariant(info.name, room: open.slug)
            if selectedRoom == open.slug, mode == .edit { selectVariant(info.name) }
        }
    }
#endif
