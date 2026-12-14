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

        /// The sidebar's piece groups by kind, filtered by `piecesFilter`.
        var pieceGroups: [SidebarGroups.KindGroup] {
            let visible: [Piece] =
                switch piecesFilter {
                case .all:
                    pieces
                case .chosen:
                    pieces.filter { $0.status == .owned || $0.status == .chosen }
                }
            return SidebarGroups.kinds(visible)
        }

        /// Whether the piece kind group for `kind` is expanded; expanded by default.
        func isKindGroupExpanded(_ kind: FurnitureKind) -> Bool {
            kindGroupExpanded[kind] ?? true
        }
    }
#endif
