import Foundation

/// What rests on what, read the same way by `windowBlocking` and by repair.
public enum Resting {
    /// Each surface item (not a ceiling light) that rests on another item, and that item: among the floor and surface
    /// items (not rugs or ceiling lights) whose top, or for an item a person placed whose seat
    /// (`Stacking.level(of:under:)`), lies within `tolerance` of its elevation and whose footprint overlaps its own,
    /// the one whose footprint overlaps it most, a tie within 1e-9 m² going to the lower ID. A surface item may rest on
    /// another surface item, so a stack is followed through `supports` until it reaches a floor item.
    public static func supports(of items: [PlacedItem], tolerance: Double) -> [String: String] {
        var result: [String: String] = [:]
        for rider in items where rider.mount == .surface && rider.kind != .ceilingLight {
            let shape = rider.footprint.shape
            var best: (id: String, overlap: Double)?
            for support in items
            where support.id != rider.id && support.kind != .rug && support.kind != .ceilingLight
                && (support.mount == .floor || support.mount == .surface)
                && abs(Stacking.level(of: support, under: rider) - rider.elevation) <= tolerance + 1e-9
            {
                let overlap = Polygon(vertices: support.footprint.corners).clipped(to: shape).area
                guard overlap > 1e-9 else { continue }
                if let current = best,
                    overlap < current.overlap - 1e-9
                        || (abs(overlap - current.overlap) <= 1e-9 && support.id > current.id)
                {
                    continue
                }
                best = (support.id, overlap)
            }
            if let best { result[rider.id] = best.id }
        }
        return result
    }

    /// Each item that stands on a seat or mattress, directly or through what it rests on, and the IDs of the pieces
    /// whose seats those are. It stands inside the piece's outer box, below its back, so the two are not taken to
    /// collide (decision 1874). Empty, at no cost, when no item has a `seatHeight`.
    public static func seats(under items: [PlacedItem], tolerance: Double) -> [String: Set<String>] {
        guard items.contains(where: { $0.seatHeight != nil }) else { return [:] }
        let supports = supports(of: items, tolerance: tolerance)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [String: Set<String>] = [:]
        for id in supports.keys {
            var seen: Set<String> = [id]
            var rider = id
            while let support = supports[rider].flatMap({ byID[$0] }), seen.insert(support.id).inserted {
                if support.seatHeight != nil, byID[rider]?.placedBy == .user {
                    result[id, default: []].insert(support.id)
                }
                rider = support.id
            }
        }
        return result
    }

    /// Each item that stands on a built-in of the room or of the closet it is in, and that built-in's ID (decision 1843):
    /// `builtIn(under:in:tolerance:)` for the surface items that rest on no other item, so an item always comes first.
    /// Like `supports`, it is read and never stored.
    public static func builtIns(under items: [PlacedItem], in room: Room, tolerance: Double) -> [String: String] {
        let found = items.compactMap { item in
            builtIn(under: item, in: room, tolerance: tolerance).map { (item.id, $0.id) }
        }
        guard !found.isEmpty else { return [:] }
        let supports = supports(of: items, tolerance: tolerance)
        return Dictionary(found.filter { supports[$0.0] == nil }, uniquingKeysWith: { first, _ in first })
    }

    /// The built-in whose top `item` stands on, whatever items are beside it: of those that hold things
    /// (`Stacking.holdsThings`), whose top lies within `tolerance` of its elevation and whose footprint overlaps its own,
    /// the one that overlaps it most; on a tie the highest, since a counter lies over its cabinets, then the lower ID.
    ///
    /// Only an item a person placed or stood there (`placedBy` `user`) has one. A model's or the solver's surface item at
    /// a counter's height rests on nothing, as before built-ins held things, so neither starts to use them (decision
    /// 1844).
    static func builtIn(under item: PlacedItem, in room: Room, tolerance: Double) -> FixedFeature? {
        guard item.mount == .surface, item.kind != .ceilingLight, item.placedBy == .user else { return nil }
        var best: (feature: FixedFeature, overlap: Double)?
        for feature in Stacking.builtIns(around: item.position, in: room)
        where abs(feature.top - item.elevation) <= tolerance + 1e-9 {
            let overlap = Polygon(vertices: feature.footprint.corners).clipped(to: item.footprint.shape).area
            guard overlap > 1e-9 else { continue }
            if let best {
                if overlap < best.overlap - 1e-9 { continue }
                if overlap <= best.overlap + 1e-9 {
                    if feature.top < best.feature.top - 1e-9 { continue }
                    if feature.top <= best.feature.top + 1e-9, feature.id > best.feature.id { continue }
                }
            }
            best = (feature, overlap)
        }
        return best?.feature
    }

    /// The items resting on `itemID`, directly or through other riders, in layout order: what `EditApplier` and repair
    /// carry with it (`RepairSession.stacks`), so a caller's reading of a locked rider matches theirs. A cycle of
    /// supports, which two thin surface items can form, is followed once (decision 495).
    public static func riders(of itemID: String, in layout: Layout, tolerance: Double) -> [String] {
        RepairSession.stacks(in: layout, tolerance: tolerance).carried[itemID] ?? []
    }
}
