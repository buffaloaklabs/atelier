import AtelierCore
import Foundation

/// Sidebar disclosure groups for the house's rooms (by import floor) and catalog pieces (by kind).
public enum SidebarGroups {
    /// A floor section in the sidebar's House list, holding the room slugs belonging to that floor in house order.
    public struct FloorGroup: Equatable, Sendable {
        public var title: String
        public var slugs: [String]

        public init(title: String, slugs: [String]) {
            self.title = title
            self.slugs = slugs
        }
    }

    /// Title of the trailing group for rooms whose floor is unknown.
    public static let otherRoomsTitle = "Other rooms"

    /// Groups `roomSlugs` by the floor of the latest import record that added each room and names a floor (by `importedAt`, then
    /// `id`).
    ///
    /// Returns `[]` when no listed room has a known floor, keeping the flat sidebar for capture-only and fixture
    /// houses. Otherwise groups appear in the order of each floor's first room in `roomSlugs`, rooms keep `roomSlugs`
    /// order inside each group, and rooms with no known floor go last under `"Other rooms"` when non-empty. Slugs in
    /// `imports` that are not in `roomSlugs` are ignored.
    public static func floors(roomSlugs: [String], imports: [ImportRecord]) -> [FloorGroup] {
        var seen: Set<String> = []
        var floorBySlug: [String: String] = [:]
        for record in imports.sorted(by: { ($0.importedAt, $0.id) > ($1.importedAt, $1.id) }) {
            for found in record.rooms {
                guard case .added(let slug) = found.status,
                    let floor = found.floor, !floor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { continue }
                // Newest first: the latest import that names a floor wins, so a later capture of the room (which has
                // no floor) keeps the floor an earlier MagicPlan import gave it.
                guard seen.insert(slug).inserted else { continue }
                floorBySlug[slug] = floor
            }
        }

        guard roomSlugs.contains(where: { floorBySlug[$0] != nil }) else { return [] }

        var groups: [FloorGroup] = []
        var groupIndexByTitle: [String: Int] = [:]
        var otherSlugs: [String] = []
        for slug in roomSlugs {
            if let floor = floorBySlug[slug] {
                if let index = groupIndexByTitle[floor] {
                    groups[index].slugs.append(slug)
                } else {
                    groupIndexByTitle[floor] = groups.count
                    groups.append(FloorGroup(title: floor, slugs: [slug]))
                }
            } else {
                otherSlugs.append(slug)
            }
        }
        if !otherSlugs.isEmpty {
            groups.append(FloorGroup(title: otherRoomsTitle, slugs: otherSlugs))
        }
        return groups
    }

    /// A kind section in the sidebar's Pieces list, holding pieces of that kind sorted by status and then name.
    public struct KindGroup: Equatable, Sendable {
        public var kind: FurnitureKind
        public var title: String
        public var pieces: [Piece]

        public init(kind: FurnitureKind, title: String, pieces: [Piece]) {
            self.kind = kind
            self.title = title
            self.pieces = pieces
        }
    }

    /// Groups `pieces` by `Piece.kind`, titled `"<Kind> (<count>)"` and sorted by that title.
    ///
    /// Inside each group, pieces are ordered owned, then chosen, then considering, and then by name
    /// (`localizedStandardCompare`).
    public static func kinds(_ pieces: [Piece]) -> [KindGroup] {
        guard !pieces.isEmpty else { return [] }
        let byKind = Dictionary(grouping: pieces, by: \.kind)
        return byKind.map { kind, members in
            let sorted = members.sorted { lhs, rhs in
                let leftRank = statusRank(lhs.status)
                let rightRank = statusRank(rhs.status)
                if leftRank != rightRank { return leftRank < rightRank }
                let nameOrder = lhs.name.localizedStandardCompare(rhs.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return lhs.id < rhs.id
            }
            return KindGroup(kind: kind, title: "\(ItemFactory.words(kind)) (\(sorted.count))", pieces: sorted)
        }
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func statusRank(_ status: Piece.Status) -> Int {
        switch status {
        case .owned: 0
        case .chosen: 1
        case .considering: 2
        }
    }
}
