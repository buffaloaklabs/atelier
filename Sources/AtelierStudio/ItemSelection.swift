import AtelierCore
import Foundation

/// The items selected on the edited plan, in the order they were selected (decision 620). A plain click selects one
/// item; Shift-click or ⌘-click adds an item or takes it out (`toggle`).
public struct ItemSelection: Sendable, Equatable {
    /// The selected items' IDs, oldest first, each once.
    public private(set) var itemIDs: [String]

    public init(_ itemIDs: [String] = []) {
        var seen: Set<String> = []
        self.itemIDs = itemIDs.filter { seen.insert($0).inserted }
    }

    /// The one selected item; `nil` when nothing or several items are selected, so a command that acts on one item
    /// is off for a multi-selection.
    public var single: String? {
        itemIDs.count == 1 ? itemIDs[0] : nil
    }

    public var isEmpty: Bool { itemIDs.isEmpty }
    public var count: Int { itemIDs.count }

    public func contains(_ itemID: String) -> Bool {
        itemIDs.contains(itemID)
    }

    /// Selects only `itemID`, or nothing with `nil`.
    public mutating func select(only itemID: String?) {
        itemIDs = itemID.map { [$0] } ?? []
    }

    /// Adds `itemID`, or takes it out when it is already selected.
    public mutating func toggle(_ itemID: String) {
        if let index = itemIDs.firstIndex(of: itemID) {
            itemIDs.remove(at: index)
        } else {
            itemIDs.append(itemID)
        }
    }

    /// Takes out every item `layout` does not hold, so the selection never names an item that is not drawn.
    public mutating func keep(in layout: Layout) {
        itemIDs.removeAll { layout.item($0) == nil }
    }
}

/// What an edit of several selected items moves or removes (decision 621).
public enum GroupMove: Sendable {
    /// The items of `itemIDs` a group move or removal acts on, in `itemIDs`' order: those in `layout` that are not
    /// locked, carry no locked rider (`EditApplier` refuses those as `lockedItem`), and do not rest on another of them,
    /// directly or through other riders, since `EditApplier` carries a rider with its support and would otherwise move
    /// it twice or refuse its removal as `sameItemTwice`. The rest stay put and do not hold the others back.
    public static func movers(of itemIDs: [String], in layout: Layout, tolerance: Double) -> [String] {
        let free = itemIDs.filter { id in
            guard let item = layout.item(id), !item.locked else { return false }
            return !Resting.riders(of: id, in: layout, tolerance: tolerance).contains {
                layout.item($0)?.locked == true
            }
        }
        let carried = Set(free.flatMap { Resting.riders(of: $0, in: layout, tolerance: tolerance) })
        return free.filter { !carried.contains($0) }
    }

    /// The items of `itemIDs` in `layout` that `movers` leaves out because they are locked or carry a locked rider:
    /// what a notice names as kept in place.
    public static func held(of itemIDs: [String], in layout: Layout, tolerance: Double) -> [String] {
        itemIDs.filter { id in
            guard let item = layout.item(id) else { return false }
            if item.locked { return true }
            return Resting.riders(of: id, in: layout, tolerance: tolerance).contains { layout.item($0)?.locked == true }
        }
    }

    /// One `lock`, or `unlock`, per item of `itemIDs` whose lock it changes, in `itemIDs`' order: an item already as
    /// asked, or not in `layout`, is left out. An item carrying a locked one has a lock of its own, and what rests on
    /// an item is not locked with it (decision 1535).
    public static func operations(locking locked: Bool, _ itemIDs: [String], in layout: Layout) -> [EditOperation] {
        itemIDs.filter { layout.item($0).map { $0.locked != locked } ?? false }
            .map { locked ? .lock(itemID: $0) : .unlock(itemID: $0) }
    }

    /// A group step's name for the Edit menu: "Move 3 items", "Remove 2 items", "Lock 3 items".
    public static func stepName(_ verb: String, count: Int) -> String {
        "\(verb) \(count) items"
    }

    /// Item IDs in words for a notice: "a", "a and b", "a, b and c".
    public static func list(_ itemIDs: [String]) -> String {
        guard let last = itemIDs.last else { return "" }
        guard itemIDs.count > 1 else { return last }
        return itemIDs.dropLast().joined(separator: ", ") + " and " + last
    }

    /// One edit per item, each to where it stands in `layout` plus `offset`; an item `layout` does not hold is left
    /// out. It is a `move`, but an item standing on another whose center leaves that piece comes down to the floor, a
    /// `stand` there (decision 1833). One on a built-in stays up while its center is over one at that height, so it slides
    /// along a counter (decision 1846). A lamp, a TV and a ceiling light never come down: they belong on no floor.
    public static func operations(
        moving itemIDs: [String], by offset: Vec2, in layout: Layout, room: Room, tolerance: Double
    ) -> [EditOperation] {
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        let builtIns = Resting.builtIns(under: layout.items, in: room, tolerance: tolerance)
        return itemIDs.compactMap { id in
            guard let item = layout.item(id) else { return nil }
            let position = item.position + offset
            guard item.mount == .surface, Stacking.canStand(item), !Stacking.needsSupport.contains(item.kind),
                supports[id].flatMap({ layout.item($0) })?.footprint.shape.contains(position) != true
            else { return .move(itemID: id, position: position) }
            if builtIns[id] != nil, let under = Stacking.builtIn(at: position, in: room),
                abs(under.top - item.elevation) <= tolerance + 1e-9
            {
                return .move(itemID: id, position: position)
            }
            return .stand(itemID: id, on: nil, position: position)
        }
    }

    /// What a drag with Option held does to `itemID`, whose center would go to `position` with the pointer at
    /// `pointer` (decision 1834).
    public static func standing(
        _ itemID: String, at position: Vec2, pointer: Vec2, in layout: Layout, room: Room, tolerance: Double
    ) -> StandingDrag {
        guard let item = layout.item(itemID), Stacking.canStand(item) else { return .nothingUnder }
        let own = Set([itemID] + Resting.riders(of: itemID, in: layout, tolerance: tolerance))
        switch Stacking.target(
            at: pointer, for: item, centeredAt: position, among: layout.items, in: room, excluding: own)
        {
        case .nothingUnder: return .nothingUnder
        case .unsuitable(let reason): return .unsuitable(reason)
        case .support(let id):
            let now =
                Resting.supports(of: layout.items, tolerance: tolerance)[itemID]
                ?? Resting.builtIns(under: layout.items, in: room, tolerance: tolerance)[itemID]
            // Slid about on the piece it already stands on, it only moves.
            let slides =
                now == id
                && Stacking.footprint(of: id, in: layout, room: room)?.shape.contains(position) == true
            return .support(
                id,
                slides
                    ? .move(itemID: itemID, position: position)
                    : .stand(itemID: itemID, on: id, position: position))
        }
    }
}

/// What a drag with Option held finds under the pointer (decision 1834).
public enum StandingDrag: Sendable, Equatable {
    /// No piece: the drag is an ordinary one.
    case nothingUnder
    /// A piece, but none the item can stand on: an ordinary drag, with the reason shown.
    case unsuitable(String)
    /// The piece or built-in the item stands on when dropped, and the edit that stands it there.
    case support(String, EditOperation)
}
