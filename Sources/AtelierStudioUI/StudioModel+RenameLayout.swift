#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A layout's name as people see it, and Rename Layout… (decision 1865). Everything about a layout stays kept under
    /// the name it was made with; only what is shown changes.
    extension StudioModel {
        /// The Rename Layout sheet: the room and the layout it was opened over, and its save.
        struct LayoutRenameState: Equatable {
            var room: String
            var layout: String
            var isSaving = false
            var error: String?
        }

        /// Whether a sheet that names or restores a layout is up.
        var showsLayoutSheet: Bool { newLayout != nil || layoutRename != nil || layoutRestore != nil }

        /// What to call the open room's layout `id`.
        func layoutName(_ id: String) -> String { layoutTitles[id] ?? id }

        /// What to call the layout `id` of the room `room`: its own name unless that room is open.
        func layoutName(_ id: String, inRoom room: String) -> String { room == openRoom?.slug ? layoutName(id) : id }

        /// What the sidebar calls the room `slug`: its name, or its folder's when it is not listed (decision 2073).
        func roomName(_ slug: String) -> String { rooms.first { $0.id == slug }?.name ?? slug }

        /// What the open room's layouts are called.
        var layoutNames: [String] { variants.map { layoutName($0.id) } }

        /// Why `name` cannot be given to a new layout, or to `renamed`; `nil` when it can. A layout's first name stays
        /// taken while it is called something else, since its history is kept under it.
        func layoutNameProblem(_ name: String, renaming renamed: String? = nil) -> String? {
            let others = variants.map(\.id).filter { $0 != renamed }
            if let problem = LayoutNaming.problem(with: name, taken: others.map { layoutName($0) }) { return problem }
            let wanted = LayoutNaming.trimmed(name).lowercased()
            return others.first { $0.lowercased() == wanted }
                .map { "“\(layoutName($0))” was first named “\($0)”. Choose another name." }
        }

        func openRenameLayout(_ id: String? = nil) {
            guard canAddLayout, let selectedRoom, let id = id ?? activeVariant,
                variants.contains(where: { $0.id == id })
            else { return }
            layoutRename = LayoutRenameState(room: selectedRoom, layout: id)
        }

        func dismissRenameLayout() {
            guard layoutRename?.isSaving != true else { return }
            layoutRename = nil
        }

        /// Calls the sheet's layout `name`. A failure keeps the sheet up with the reason. Returns whether it is called
        /// that now.
        @discardableResult
        func renameLayout(to name: String) async -> Bool {
            let name = LayoutNaming.trimmed(name)
            guard let sheet = layoutRename, !sheet.isSaving, !name.isEmpty, let openRoom, openRoom.slug == sheet.room
            else { return false }
            if let problem = layoutNameProblem(name, renaming: sheet.layout) {
                layoutRename?.error = problem
                return false
            }
            layoutRename?.isSaving = true
            layoutRename?.error = nil
            let store = openRoom.store
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<[String: String], ProjectStoreError> in
                do throws(ProjectStoreError) {
                    try store.renameVariant(sheet.layout, to: name)
                    return .success(try store.manifest().titles)
                } catch {
                    return .failure(error)
                }
            }.value
            layoutRename?.isSaving = false
            switch result {
            case .success(let titles):
                layoutRename = nil
                if self.openRoom?.slug == sheet.room {
                    layoutTitles = titles
                    // The scene carries the name (decision 1985).
                    anchoredLayoutChanged(room: sheet.room, variant: sheet.layout)
                }
                return true
            case .failure(.variantExists):
                layoutRename?.error = LayoutNaming.problem(with: name, taken: [name])
            case .failure(let error):
                layoutRename?.error = Notice.words(saving: error)
            }
            return false
        }
    }
#endif
