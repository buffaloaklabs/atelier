import Foundation

/// The gap the solver keeps between neighboring chairs around a table (`RuleConstants.diningChairGap`), read the same
/// way by every stage that places or moves a chair: proposals, the hill-climb and steadying. No rule reads it.
enum ChairSpacing {
    /// The gap between `item`'s footprint and each other member's of an `around` relation naming it, whatever side of
    /// the table each stands on (an end chair slid toward a corner meets a side chair across it), the nearest first;
    /// empty when the item is in no such relation.
    static func gaps(
        of item: PlacedItem, in layout: Layout, relationships: [Relationship], room: Room
    ) -> [(neighbor: String, gap: Double)] {
        var result: [(neighbor: String, gap: Double)] = []
        let shape = item.footprint.shape
        for relationship in relationships {
            guard case .around(let members, _) = relationship, members.contains(item.id) else { continue }
            for id in members where id != item.id && !result.contains(where: { $0.neighbor == id }) {
                guard let other = layout.item(id) else { continue }
                result.append((id, shape.distance(to: other.footprint.shape)))
            }
        }
        return result.sorted { $0.gap < $1.gap || ($0.gap == $1.gap && $0.neighbor < $1.neighbor) }
    }

    /// The neighbor `item` stands closer than `gap` to, with the gap, or `nil` when it keeps the gap from every one.
    static func crowded(
        _ item: PlacedItem, in layout: Layout, relationships: [Relationship], room: Room, gap: Double
    ) -> (neighbor: String, gap: Double)? {
        gaps(of: item, in: layout, relationships: relationships, room: room).first { $0.gap < gap - 1e-9 }
    }

    /// Whether moving `changed` from `before` to `after` brings a chair closer than `gap` to a neighbor and closer
    /// than it was: a move may not crowd chairs, but one that leaves an already crowded pair no closer is allowed, so a
    /// layout repair packed is not frozen.
    static func crowds(
        _ changed: [String], from before: Layout, to after: Layout, relationships: [Relationship], room: Room,
        gap: Double
    ) -> Bool {
        for id in changed {
            guard let item = after.item(id) else { continue }
            let was =
                before.item(id).map {
                    Dictionary(
                        gaps(of: $0, in: before, relationships: relationships, room: room).map {
                            ($0.neighbor, $0.gap)
                        },
                        uniquingKeysWith: min)
                } ?? [:]
            for (neighbor, now) in gaps(of: item, in: after, relationships: relationships, room: room)
            where now < gap - 1e-9 && now < (was[neighbor] ?? .infinity) - 1e-9 {
                return true
            }
        }
        return false
    }
}
