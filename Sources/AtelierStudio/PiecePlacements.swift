import AtelierCore
import Foundation

/// One item naming a piece: the room and layout it stands in.
public struct PiecePlacement: Sendable, Equatable {
    public var roomSlug: String
    public var roomName: String
    public var variant: String
    public var itemID: String
    /// Whether `variant` is the room's active layout.
    public var isActive: Bool

    public init(roomSlug: String, roomName: String, variant: String, itemID: String, isActive: Bool) {
        self.roomSlug = roomSlug
        self.roomName = roomName
        self.variant = variant
        self.itemID = itemID
        self.isActive = isActive
    }
}

/// Where each piece stands across the house: every item naming a piece in every layout of every room, read from the
/// rooms' packages. It decodes every layout of the house, so the studio runs it off the main actor.
public enum PiecePlacements {
    /// Whether the items that name a piece, or the pieces they name, are not the same in the two layouts.
    public static func differ(_ before: Layout, _ after: Layout) -> Bool {
        func pieces(_ layout: Layout) -> [String: String] {
            Dictionary(
                layout.items.compactMap { item in item.pieceID.map { (item.id, $0) } }, uniquingKeysWith: { $1 })
        }
        return pieces(before) != pieces(after)
    }

    /// Every item naming a piece in every variant of every room of the house, by piece ID: each piece's placements in
    /// active layouts first, then the rest, each group in the house's room order and each project's variant order. A
    /// room or variant that cannot be read is skipped and listed in `problems`. A canceled task stops at the next room
    /// and returns what it has read, which its caller drops (decision 2037).
    public static func read(house: House) -> (byPiece: [String: [PiecePlacement]], problems: [String]) {
        let rooms: [HouseRoom]
        do {
            rooms = try house.rooms()
        } catch {
            return ([:], [error.description])
        }
        var active: [String: [PiecePlacement]] = [:]
        var inactive: [String: [PiecePlacement]] = [:]
        var problems: [String] = []
        for room in rooms {
            if Task.isCancelled { break }
            let found = read(room: room, in: house)
            problems += found.problems
            for (pieceID, placements) in found.byPiece {
                for placement in placements {
                    if placement.isActive {
                        active[pieceID, default: []].append(placement)
                    } else {
                        inactive[pieceID, default: []].append(placement)
                    }
                }
            }
        }
        var byPiece: [String: [PiecePlacement]] = [:]
        for pieceID in Set(active.keys).union(inactive.keys) {
            byPiece[pieceID] = (active[pieceID] ?? []) + (inactive[pieceID] ?? [])
        }
        return (byPiece, problems)
    }

    /// The placements of one room, in its variants' order; for refreshing that room alone after an edit.
    public static func read(room: HouseRoom, in house: House) -> (
        byPiece: [String: [PiecePlacement]], problems: [String]
    ) {
        if let problem = room.problem { return ([:], ["\(room.name): \(problem)"]) }
        let store: ProjectStore
        let manifest: ProjectManifest
        do {
            store = try house.store(forRoom: room.slug)
            manifest = try store.manifest()
        } catch {
            return ([:], ["\(room.name): \(error)"])
        }
        var byPiece: [String: [PiecePlacement]] = [:]
        var problems: [String] = []
        for variant in manifest.variants {
            let layout: Layout
            do {
                layout = try store.layout(variant: variant.name)
            } catch {
                problems.append("\(room.name) · \(variant.displayName): \(error.description)")
                continue
            }
            for item in layout.items {
                guard let pieceID = item.pieceID else { continue }
                byPiece[pieceID, default: []].append(
                    PiecePlacement(
                        roomSlug: room.slug, roomName: room.name, variant: variant.name, itemID: item.id,
                        isActive: variant.name == manifest.activeVariant))
            }
        }
        return (byPiece, problems)
    }

    /// A piece's placements in words, for the sidebar: "In Living room" when an active layout names it, "In 3 layouts
    /// of Living room" when only other layouts do, or "Not placed".
    public static func summary(_ placements: [PiecePlacement]) -> String {
        func rooms(_ list: [PiecePlacement]) -> [String] {
            var names: [String] = []
            for placement in list where !names.contains(placement.roomName) { names.append(placement.roomName) }
            return names
        }
        let active = rooms(placements.filter(\.isActive))
        if !active.isEmpty { return "In " + ListFormatter.localizedString(byJoining: active) }
        guard !placements.isEmpty else { return "Not placed" }
        let layouts = Set(placements.map { "\($0.roomSlug)/\($0.variant)" }).count
        let noun = layouts == 1 ? "layout" : "layouts"
        let names = rooms(placements)
        return names.count == 1 ? "In \(layouts) \(noun) of \(names[0])" : "In \(layouts) \(noun)"
    }
}
