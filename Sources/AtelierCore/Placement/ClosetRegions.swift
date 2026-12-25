import Foundation

/// Where each item of a layout stands: in the room, or in one of its closets (decision 1314).
///
/// Nothing is stored. An item stands in a closet when the center of its footprint lies inside that closet's polygon;
/// otherwise it stands in the room, including when its center is in the wall between the two or outside both, and then
/// it answers to the room's containment rule as it always has. A surface item follows its own center, so a lamp on a
/// dresser in a closet is a closet item. An item is wholly in one region: nothing here splits a footprint across a
/// doorway.
public enum ClosetRegions {
    /// The items of one closet, in the layout's order.
    public struct ClosetItems: Sendable, Equatable {
        public var closetID: String
        public var items: [PlacedItem]

        public init(closetID: String, items: [PlacedItem]) {
            self.closetID = closetID
            self.items = items
        }
    }

    /// A layout split by where its items stand.
    public struct Split: Sendable, Equatable {
        /// The layout without its closet items: zones, focal points and everything else kept.
        public var room: Layout
        /// Each closet holding items, in the room's closet order, items in the layout's order.
        public var closets: [ClosetItems]

        public init(room: Layout, closets: [ClosetItems]) {
            self.room = room
            self.closets = closets
        }
    }

    /// How a finding's message and repair's reason begin when they are about a closet's items: "In <closet-id>: "
    /// (decisions 1315 and 1316). What writes one and what looks for one both read it here.
    public static func messagePrefix(_ closetID: String) -> String {
        "In \(closetID): "
    }

    /// How repair's reason begins when the room and its closets, each repaired, together fall under the soft floor
    /// or still break a hard rule (decision 1316).
    public static let jointRepairOpening = "The room and its closets repaired together"

    /// What repair says of a move it does not make because an item would change regions (decision 1316).
    public static let regionChange = "into or out of a closet"

    /// The closet the item stands in: the first whose polygon contains its footprint's center; nil in the room.
    public static func closetID(of item: PlacedItem, in room: Room) -> String? {
        guard let closets = room.closets, !closets.isEmpty else { return nil }
        let center = item.footprint.center
        return closets.first { $0.polygon.contains(center) }?.id
    }

    /// `layout` split by where each item stands. With no closets, or no item in one, `room` is `layout` itself.
    public static func split(_ layout: Layout, in room: Room) -> Split {
        guard let closets = room.closets, !closets.isEmpty else { return Split(room: layout, closets: []) }
        var roomItems: [PlacedItem] = []
        var byCloset: [String: [PlacedItem]] = [:]
        for item in layout.items {
            if let closetID = closetID(of: item, in: room) {
                byCloset[closetID, default: []].append(item)
            } else {
                roomItems.append(item)
            }
        }
        guard !byCloset.isEmpty else { return Split(room: layout, closets: []) }
        var roomLayout = layout
        roomLayout.items = roomItems
        let groups = closets.compactMap { closet in
            byCloset[closet.id].map { ClosetItems(closetID: closet.id, items: $0) }
        }
        return Split(room: roomLayout, closets: groups)
    }

    /// `layout` with `items` appended after its own, for a result that must keep the closets' items.
    public static func rejoin(_ layout: Layout, _ items: [PlacedItem]) -> Layout {
        guard !items.isEmpty else { return layout }
        var joined = layout
        joined.items.append(contentsOf: items)
        return joined
    }

    /// Every closet item of `layout`, in order.
    public static func closetItems(of layout: Layout, in room: Room) -> [PlacedItem] {
        guard room.closets?.isEmpty == false else { return [] }
        return layout.items.filter { closetID(of: $0, in: room) != nil }
    }

    /// `layout` with each of `items`, the closet items a caller must keep, exactly as given, or with `locked` locked, so
    /// repair leaves it where it stands: in the place of the layout's item of its ID, else after the others. A focal
    /// point that names one is dropped, since a closet's item belongs to no zone (decision 1314). With no items it is
    /// `layout` itself.
    public static func keeping(_ items: [PlacedItem], in layout: Layout, locked: Bool) -> Layout {
        var kept = layout
        for original in items {
            var item = original
            if locked { item.locked = true }
            if let index = kept.items.firstIndex(where: { $0.id == item.id }) {
                kept.items[index] = item
            } else {
                kept.items.append(item)
            }
            for index in kept.zones.indices where kept.zones[index].focalPoint == .item(id: item.id) {
                kept.zones[index].focalPoint = nil
            }
        }
        return kept
    }

    /// The closets of `room` whose items fail a hard rule in `report`, in the room's order. A failure the owner ignored is
    /// none.
    public static func failingClosets(in report: RuleReport, of room: Room) -> [Closet] {
        (room.closets ?? []).filter { closet in
            report.findings.contains {
                $0.severity == .hard && $0.status == .fail && $0.closetID == closet.id
            }
        }
    }
}

extension Closet {
    /// 1.20 m: a closet at least this deep from its door's wall is a walk-in. An interpretation, not a rule threshold:
    /// the least depth in which a person stands inside with the door behind them (decision 1314).
    public static let walkInDepth = 1.20

    /// Whether this closet is a walk-in: at least `walkInDepth` across from its first opening's wall, within a
    /// nanometer, so a closet drawn exactly 1.20 m deep is one. `false` when its size cannot be read.
    public func isWalkIn(in room: Room) -> Bool {
        guard let size = size(in: room) else { return false }
        return size.across >= Closet.walkInDepth - 1e-9
    }

    /// Where one of the closet's openings meets its outline (decision 1431).
    public struct Doorway: Sendable, Equatable {
        public var openingID: String
        /// Index into the normalized outline's edges.
        public var edge: Int
        /// Meters along that edge from its first vertex, cut to the edge: 0 ≤ start < end ≤ its length.
        public var start: Double
        public var end: Double
        /// The points of the room's wall line straight in from `start` and `end`.
        public var wallStart: Vec2
        public var wallEnd: Vec2
    }

    /// Where each opening meets the closet, one per opening in `openingIDs` order; `nil` when any cannot be placed (an
    /// invalid closet).
    ///
    /// A doorway is centered where the opening's center, moved straight out through the room's wall, meets the edge it
    /// faces, and is as wide as the opening, cut to the edge.
    public func doorways(in room: Room) -> [Doorway]? {
        let polygon = self.polygon.normalized()
        guard polygon.vertices.count >= 3 else { return nil }
        let edges = polygon.edges
        let tolerance = RuleConstants.standard.containmentTolerance
        var doorways: [Doorway] = []
        for openingID in openingIDs {
            guard let opening = room.opening(openingID), let wall = room.wall(opening.wallID),
                let index = Room.facingEdge(of: opening, on: wall, in: polygon, tolerance: tolerance),
                let middle = opening.segment(in: room)?.midpoint
            else { return nil }
            let edge = edges[index]
            let direction = edge.direction
            let outward = -wall.inwardNormal
            // How far out the edge is; the edge is within 5° of the wall, so the two never run parallel.
            let distance = (edge.a - middle).cross(direction) / outward.cross(direction)
            let center = (middle + outward * distance - edge.a).dot(direction)
            let start = max(center - opening.width / 2, 0)
            let end = min(center + opening.width / 2, edge.length)
            guard end > start else { return nil }
            let onWall = { (along: Double) in
                let point = edge.a + direction * along
                return point - outward * (point - wall.start).dot(outward)
            }
            doorways.append(
                Doorway(
                    openingID: openingID, edge: index, start: start, end: end, wallStart: onWall(start),
                    wallEnd: onWall(end)))
        }
        return doorways
    }

    /// This closet as a room in the same frame, validated: its polygon as the outline, `ceilingHeight`, walls
    /// "<closet-id>-wall-<n>" around it, its built-ins (decision 1810), type `.other`, and each of its openings placed on the facing
    /// edge under its own ID as a `door` (a passage stays a passage), same width, sill and height, the swing seen from
    /// inside: `inward` and `outward` exchanged, `nearStart` and `nearEnd` exchanged, style and leaves kept, nil kept.
    /// An opening taller than the closet is cut to its ceiling, so the items of a closet stored lower than its door are
    /// still checked (decision 1430). nil when the closet's openings cannot be placed (an invalid closet), or one's sill
    /// is at or above the ceiling.
    ///
    /// The facing edge runs against the room's wall, as two neighboring counterclockwise outlines do, so the hinge's
    /// end is read from where it physically is: the same end of the doorway, named from the closet's side. The
    /// opening lies where `doorways(in:)` says (decision 1431): one that reaches past a corner of the closet, by the
    /// tolerance validation allows, is cut to the edge (decision 1311).
    public func asRoom(in room: Room) -> Room? {
        let polygon = self.polygon.normalized()
        guard polygon.vertices.count >= 3, !openingIDs.isEmpty, let doorways = doorways(in: room) else {
            return nil
        }
        let outline = polygon.vertices
        let edges = polygon.edges
        let walls = edges.indices.map { index in
            Wall(id: "\(id)-wall-\(index + 1)", start: edges[index].a, end: edges[index].b, height: ceilingHeight)
        }
        var openings: [Opening] = []
        for doorway in doorways {
            guard let opening = room.opening(doorway.openingID), let span = opening.segment(in: room) else {
                return nil
            }
            let edge = edges[doorway.edge]
            let along = { (point: Vec2) in (point - edge.a).dot(edge.direction) }
            let width = doorway.end - doorway.start
            let isWhole = abs(width - opening.width) <= 1e-9
            let height = reachesAboveCeiling(opening) ? ceilingHeight - opening.sillHeight : opening.height
            guard height > 0 else { return nil }
            var placed = Opening(
                id: opening.id, kind: opening.kind == .passage ? .passage : .door, wallID: walls[doorway.edge].id,
                offset: doorway.start, width: isWhole ? opening.width : width,
                sillHeight: opening.sillHeight, height: height)
            if var swing = opening.swing {
                swing.direction = swing.direction.map { $0 == .inward ? .outward : .inward }
                if let hinge = swing.hinge {
                    // The hinge's physical end of the doorway, named from the closet's edge.
                    let hingePoint = hinge == .nearStart ? span.a : span.b
                    let otherPoint = hinge == .nearStart ? span.b : span.a
                    swing.hinge = along(hingePoint) <= along(otherPoint) ? .nearStart : .nearEnd
                }
                placed.swing = swing
            }
            openings.append(placed)
        }
        let derived = Room(
            id: id, name: name ?? id, roomType: .other, outline: outline, ceilingHeight: ceilingHeight, walls: walls,
            openings: openings, fixedFeatures: fixedFeatures ?? [], provenance: room.provenance)
        return try? derived.validated()
    }
}
