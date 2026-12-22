#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Sidebar disclosure groups: rooms by import floor and pieces by kind, with in-memory expansion state
    /// (decisions 900 and 901).
    extension StudioModel {
        /// Recomputes `floorGroups` from the current `rooms` and `imports`.
        func refreshFloorGroups() {
            floorGroups = SidebarGroups.floors(roomSlugs: rooms.map(\.id), imports: imports)
        }

        /// The room entries belonging to `group`, in the group's order.
        func rooms(in group: SidebarGroups.FloorGroup) -> [RoomEntry] {
            let bySlug = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return group.slugs.compactMap { bySlug[$0] }
        }

        /// Whether the floor group titled `title` is expanded; expanded by default.
        func isFloorGroupExpanded(_ title: String) -> Bool {
            floorGroupExpanded[title] ?? true
        }

        /// The sidebar's piece groups by kind, filtered by `piecesFilter` and the search field.
        var pieceGroups: [SidebarGroups.KindGroup] {
            let visible: [Piece] =
                switch piecesFilter {
                case .all:
                    pieces
                case .chosen:
                    pieces.filter { $0.status == .owned || $0.status == .chosen }
                }
            return SidebarGroups.kinds(visible.filter { PieceSearch.matches($0, pieceSearch) })
        }

        var isSearchingPieces: Bool { !PieceSearch.words(pieceSearch).isEmpty }

        /// Whether the piece kind group for `kind` is expanded; expanded by default, and always during a search, so no
        /// match is hidden in a closed group (decision 1416).
        func isKindGroupExpanded(_ kind: FurnitureKind) -> Bool {
            isSearchingPieces || kindGroupExpanded[kind] ?? true
        }

        /// Opens or closes a kind's group, which stays as it was before a search once the search is cleared.
        func setKindGroup(_ kind: FurnitureKind, expanded: Bool) {
            if !isSearchingPieces { kindGroupExpanded[kind] = expanded }
        }
    }
#endif
