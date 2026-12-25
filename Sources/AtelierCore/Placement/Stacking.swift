import Foundation

/// Standing one piece on another (decision 1830): what may stand on what, what the studio offers, and how high a stack
/// may go. What rests on what is `Resting.supports`' to say; nothing here is stored in a layout.
public enum Stacking {
    /// The kinds that belong on a piece, never on the floor.
    public static let needsSupport: Set<FurnitureKind> = [.tableLamp, .tv]

    /// The kinds the studio never offers to stand something on: seats (a bench is offered, and an ottoman is none),
    /// beds and cribs, and kinds with no level top. `EditApplier` refuses only what `canStand` does.
    public static let neverOffered: Set<FurnitureKind> = [
        .sofa, .loveseat, .sectional, .armchair, .deskChair, .diningChair, .bed, .crib, .rug, .floorLamp, .tableLamp,
        .wallLamp, .ceilingLight, .tv, .plant, .wallArt, .mirror,
    ]

    /// The least share of an item's footprint a piece must hold to be offered (decision 1832): a sofa is not offered a
    /// side table, a basket wider than a nightstand is.
    public static let leastShareHeld = 0.25

    /// Whether `item` can stand on another, and another on it: not a rug, a ceiling light or an item hung on a wall.
    public static func canStand(_ item: PlacedItem) -> Bool {
        item.kind != .rug && item.kind != .ceilingLight && item.mount != .wall
    }

    /// What an item `canStand` refuses is, for a sentence.
    static func hungWords(_ item: PlacedItem) -> String {
        switch item.kind {
        case .rug: "a rug"
        case .ceilingLight: "a ceiling light"
        default: "hung on a wall"
        }
    }

    /// The height of the item's top above the floor.
    public static func top(of item: PlacedItem) -> Double { item.elevation + item.size.height }

    /// Whether `item`, raised by `rise`, would reach more than `containmentTolerance` above the ceiling over it: its
    /// closet's, else the room's highest point.
    public static func passesCeiling(_ item: PlacedItem, raisedBy rise: Double = 0, in room: PreparedRoom) -> Bool {
        let closet = ClosetRegions.closetID(of: item, in: room.room).flatMap { room.room.closet($0) }
        let ceiling = closet?.ceilingHeight ?? room.room.ceilingPeakHeight ?? room.room.ceilingHeight
        return top(of: item) + rise > ceiling + room.constants.containmentTolerance + 1e-9
    }

    /// Where an item asked for at `point` stands on `support`: there when that is over the support, else at the
    /// support's center.
    public static func landing(at point: Vec2, on support: PlacedItem) -> Vec2 {
        support.footprint.shape.contains(point) ? point : support.position
    }

    /// The share of `item`'s footprint that `support` holds with the item's center at `position`.
    public static func shareHeld(of item: PlacedItem, at position: Vec2, by support: PlacedItem) -> Double {
        var footprint = item.footprint
        footprint.center = position
        let area = item.size.width * item.size.depth
        guard area > 0 else { return 0 }
        return Polygon(vertices: support.footprint.corners).clipped(to: footprint.shape).area / area
    }

    /// Whether the studio offers `support` to stand `item` on, asked for at `point`: a piece with a level top that is
    /// no seat or bed, and that holds at least `leastShareHeld` of the item.
    public static func isOffered(_ support: PlacedItem, to item: PlacedItem, at point: Vec2) -> Bool {
        support.id != item.id && canStand(support) && !neverOffered.contains(support.kind)
            && shareHeld(of: item, at: landing(at: point, on: support), by: support) >= leastShareHeld - 1e-9
    }

    /// What is under a pointer that asks to stand an item.
    public enum Target: Sendable, Equatable {
        case nothingUnder
        /// Pieces, but none that is offered; why the highest is not, in words.
        case unsuitable(String)
        case support(String)
    }

    /// The highest piece under `pointer` that is offered to `item`, asked for with its center at `position`; so a table
    /// with a lamp on it is found through the lamp. Rugs, ceiling lights and items on a wall are not under it, nor are
    /// `excluded` items.
    public static func target(
        at pointer: Vec2, for item: PlacedItem, centeredAt position: Vec2, among items: [PlacedItem],
        excluding excluded: Set<String> = []
    ) -> Target {
        let under = items.enumerated()
            .filter {
                !excluded.contains($0.element.id) && canStand($0.element)
                    && $0.element.footprint.shape.contains(pointer)
            }
            .sorted { a, b in
                let (ta, tb) = (top(of: a.element), top(of: b.element))
                return abs(ta - tb) > 1e-9 ? ta > tb : a.offset < b.offset
            }
            .map(\.element)
        guard let highest = under.first else { return .nothingUnder }
        if let support = under.first(where: { isOffered($0, to: item, at: position) }) { return .support(support.id) }
        // A piece that would do but for its size says more than the lamp on it.
        if let small = under.first(where: { !neverOffered.contains($0.kind) }) {
            return .unsuitable("\(item.id) is too big to stand on \(small.id).")
        }
        return .unsuitable("Nothing stands on \(highest.id).")
    }

    /// A piece an item could stand on, for a menu.
    public struct Choice: Sendable, Equatable {
        public var supportID: String
        /// Why the item cannot stand there, in words; `nil` when it can.
        public var refusal: String?
    }

    /// The pieces `itemID` could stand on, for its menu: those offered, less any that rests on it, those under it first,
    /// the one it covers most before the others, then in layout order. One `EditApplier` refuses, because it is locked
    /// or the stack would pass the ceiling, is listed with the reason. What it stands on now is always listed. Empty
    /// for an item that stands on nothing (`canStand`).
    public static func choices(for itemID: String, in layout: Layout, room: PreparedRoom) -> [Choice] {
        guard let item = layout.item(itemID), canStand(item) else { return [] }
        let tolerance = room.constants.restingTolerance
        let riders = Set(Resting.riders(of: itemID, in: layout, tolerance: tolerance))
        let current = Resting.supports(of: layout.items, tolerance: tolerance)[itemID]
        let offered = layout.items.enumerated().filter { _, support in
            !riders.contains(support.id)
                && (support.id == current || isOffered(support, to: item, at: item.position))
        }
        let ranked = offered.map { index, support in
            (index: index, support: support, held: shareHeld(of: item, at: item.position, by: support))
        }
        .sorted { a, b in abs(a.held - b.held) > 1e-9 ? a.held > b.held : a.index < b.index }
        return ranked.map { entry in
            guard entry.support.id != current else { return Choice(supportID: entry.support.id, refusal: nil) }
            let result = EditApplier.apply(
                [.stand(itemID: itemID, on: entry.support.id)], to: layout, in: room, turnsFreely: true,
                placesInClosets: true)
            let refusal =
                result.refused.first?.message
                ?? result.issues.first.map { "That leaves the layout invalid: \($0.problem)" }
            return Choice(supportID: entry.support.id, refusal: refusal)
        }
    }
}
