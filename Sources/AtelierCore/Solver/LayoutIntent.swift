import Foundation

/// A layout's scoped items read back into a design intent, with every other item kept as it stands: what the solver
/// reads to offer another arrangement of part of a layout (`LayoutIntent.derive`, decision 1205).
public struct DerivedIntent: Sendable, Equatable {
    /// The scoped items only, each at its own size, and the layout's zones as `ZoneIntent`s.
    public var intent: DesignIntent
    /// Every item outside the scope, and every locked item, as they stand, in layout order.
    public var keptItems: [PlacedItem]
    /// The unlocked items in scope, in layout order.
    public var scopedItemIDs: [String]
    /// What a person stood on the seat of a scoped item, in layout order: in neither the intent nor `keptItems`, since
    /// the solver stands nothing on a seat. It goes where its seat goes (decision 1874).
    public var carriedItemIDs: [String]

    public init(
        intent: DesignIntent, keptItems: [PlacedItem], scopedItemIDs: [String], carriedItemIDs: [String] = []
    ) {
        self.carriedItemIDs = carriedItemIDs
        self.intent = intent
        self.keptItems = keptItems
        self.scopedItemIDs = scopedItemIDs
    }
}

/// Reads a layout's items back into a `DesignIntent` (decision 1205; the planner's call, changeable).
///
/// - **The scope.** `.item` takes that item, `.zone` the items whose `zoneID` names it, `.room` every item; each
///   without its locked items. An unlocked item resting on a scoped item, directly or through other riders, joins the
///   scope, and an item carrying a locked rider leaves it first, as `EditApplier` and repair carry and hold stacks
///   (`RepairSession.stacks`), so a held support's unlocked riders stay kept unless the scope names them itself.
/// - **Each scoped item** becomes an `ItemIntent` with its kind, its zone and its mount, each dimension a fixed range at
///   its own size, `required`, and `isAnchor` on the first scoped seat or bed of each zone in layout order. An item with no
///   zone takes a zone the intent adds, `unzoned` (a number added while that ID is taken), with purpose `storage`,
///   which no rule's set of purposes names, since the solver validates its intent and an item's zone must name one.
/// - **An item standing in a closet** is never scoped: it is held as a locked one is, kept as it stands, and no
///   relation names it, since the solver places items in the room alone and refuses one that does (decision 1316). One
///   standing on a built-in is held too, with what it carries, since the solver stands nothing on one (decision 1844).
/// - **An item a person stood on a seat or a bed**, and what it carries, is never scoped either. When its seat is, it
///   is left out of the intent and goes with the seat (`carriedItemIDs`); else it is kept as it stands. One that is a
///   zone's focal item holds its seat in place, since the intent must hold what a focal point names (decision 1874).
/// - **Relations** come from a fixed list of candidates, and one is kept only when `RelationGeometry.check` finds it
///   holds in the layout, so a derived intent never states a relation the layout breaks: `againstWall` with no wall
///   named, for each scoped item; `facesFocalPoint` for a seat in a zone with a focal point; `seatedAt` for a desk chair
///   and its nearest desk; `centeredOn` for an item resting on a scoped item, so the solver places the support first
///   and the rider on it (decision 1210); `beside` for a side table or nightstand within `besideReach` of a seat, the
///   nearest, on the side it stands; and `onRug` with front legs, per rug, for the floor items whose footprints meet
///   it, each member kept only when its own front legs rest on the rug. A candidate whose items are all kept is not
///   stated.
public enum LayoutIntent {
    /// How near a side table or nightstand must stand to a seat for `beside` to be a candidate: 0.3 m between their
    /// footprints. Source: interpretation (decision 1205).
    public static let besideReach = 0.3

    /// The purpose of the zone an unzoned scoped item is given.
    static let unzonedPurpose = ZonePurpose.storage

    /// `nil` when the scope holds no unlocked item, or names no item or zone of the layout.
    public static func derive(
        from layout: Layout, scope: AlternativeScope, in room: PreparedRoom, profile: DesignProfile?
    ) -> DerivedIntent? {
        let tolerance = room.constants.restingTolerance
        var setApart = Set(ClosetRegions.closetItems(of: layout, in: room.room).map(\.id))
        for id in Resting.builtIns(under: layout.items, in: room.room, tolerance: tolerance).keys {
            setApart.insert(id)
            setApart.formUnion(Resting.riders(of: id, in: layout, tolerance: tolerance))
        }
        let seated = Resting.seats(under: layout.items, tolerance: tolerance)
        for id in seated.keys where layout.zones.contains(where: { $0.focalPoint == .item(id: id) }) {
            setApart.insert(id)
        }
        var holding = layout
        for index in holding.items.indices where setApart.contains(holding.items[index].id) {
            holding.items[index].locked = true
        }
        let stacks = RepairSession.stacks(in: holding, tolerance: tolerance)

        var chosen: Set<String>
        switch scope {
        case .item(let id):
            guard layout.item(id) != nil else { return nil }
            chosen = [id]
        case .zone(let id):
            guard layout.zone(id) != nil else { return nil }
            chosen = Set(layout.items.filter { $0.zoneID == id }.map(\.id))
        case .room:
            chosen = Set(layout.items.map(\.id))
        }
        let locked = Set(holding.items.filter(\.locked).map(\.id))
        // A support holding a locked rider leaves the scope first, so its other riders never join it on its account.
        chosen.subtract(locked)
        chosen.subtract(stacks.heldBy.keys)
        for id in Array(chosen) {
            for rider in stacks.carried[id] ?? [] where !locked.contains(rider) { chosen.insert(rider) }
        }
        chosen.subtract(stacks.heldBy.keys)
        chosen.subtract(seated.keys)

        let scoped = layout.items.filter { chosen.contains($0.id) }
        guard !scoped.isEmpty else { return nil }
        let carried = layout.items.map(\.id).filter { seated[$0]?.isDisjoint(with: chosen) == false }
        let kept = layout.items.filter { !chosen.contains($0.id) && !carried.contains($0.id) }

        var zones = layout.zones.map { ZoneIntent(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) }
        var unzonedID: String?
        if scoped.contains(where: { $0.zoneID == nil }) {
            var id = "unzoned"
            var number = 2
            while zones.contains(where: { $0.id == id }) {
                id = "unzoned-\(number)"
                number += 1
            }
            zones.append(ZoneIntent(id: id, purpose: unzonedPurpose))
            unzonedID = id
        }

        var anchoredZones: Set<String> = []
        let items = scoped.map { item -> ItemIntent in
            let zoneID = item.zoneID ?? unzonedID ?? ""
            let isAnchor = (item.kind.isSeating || item.kind == .bed) && anchoredZones.insert(zoneID).inserted
            return ItemIntent(
                id: item.id, kind: item.kind, zoneID: zoneID,
                widthRange: LengthRange(min: item.size.width, max: item.size.width),
                depthRange: LengthRange(min: item.size.depth, max: item.size.depth),
                heightRange: LengthRange(min: item.size.height, max: item.size.height), required: true,
                isAnchor: isAnchor, mount: item.mount)
        }

        var standing = ClosetRegions.split(layout, in: room.room).room
        standing.items.removeAll { carried.contains($0.id) }
        let angled = profile?.allowsAngledFurniture == true
        let judged = standing
        func holds(_ relationship: Relationship) -> Bool {
            RelationGeometry.check(
                relationship, in: judged, room: room, directions: room.directions, constants: room.constants,
                angledFurniture: angled
            ).status == .holds
        }
        let relationships = candidateRelations(in: standing, scoped: chosen, restingTolerance: tolerance)
            .compactMap { candidate -> Relationship? in
                // A rug's members are kept one by one, so one item off the rug does not drop the others.
                if case .onRug(let members, let rug, let legs) = candidate {
                    let on = members.filter { holds(.onRug(items: [$0], rug: rug, legs: legs)) }
                    guard chosen.contains(rug) || on.contains(where: chosen.contains) else { return nil }
                    let relationship = Relationship.onRug(items: on, rug: rug, legs: legs)
                    return !on.isEmpty && holds(relationship) ? relationship : nil
                }
                return holds(candidate) ? candidate : nil
            }

        let intent = DesignIntent(
            zones: zones, items: items, relationships: relationships, style: layout.style,
            rationale: "Another arrangement of \(scoped.map(\.id).joined(separator: ", ")) in \(layout.id).")
        return DerivedIntent(intent: intent, keptItems: kept, scopedItemIDs: scoped.map(\.id), carriedItemIDs: carried)
    }

    /// The candidate relations of the scoped items, in a fixed order: per scoped item in layout order, `againstWall`,
    /// `facesFocalPoint`, `centeredOn`, `seatedAt` and `beside`; then `onRug` per rug in layout order. Each
    /// names at least one scoped item.
    static func candidateRelations(in layout: Layout, scoped: Set<String>, restingTolerance: Double)
        -> [Relationship]
    {
        var result: [Relationship] = []
        let seats = layout.items.filter { $0.kind.isSeating && $0.mount == .floor }
        let desks = layout.items.filter { $0.kind == .desk }
        let supports = Resting.supports(of: layout.items, tolerance: restingTolerance)

        func nearest(to item: PlacedItem, among others: [PlacedItem]) -> (item: PlacedItem, gap: Double)? {
            let shape = item.footprint.shape
            var best: (item: PlacedItem, gap: Double)?
            for other in others where other.id != item.id {
                let gap = shape.distance(to: other.footprint.shape)
                if gap < (best?.gap ?? .infinity) - 1e-9 { best = (other, gap) }
            }
            return best
        }

        for item in layout.items {
            let itemScoped = scoped.contains(item.id)
            if itemScoped {
                result.append(.againstWall(item: item.id, wallID: nil))
                if item.kind.isSeating, let zoneID = item.zoneID, layout.zone(zoneID)?.focalPoint != nil {
                    result.append(.facesFocalPoint(item: item.id, distanceRange: nil))
                }
                // A kept support already stands, so a rider scoped without it may go to another surface.
                if let support = supports[item.id], scoped.contains(support) {
                    result.append(.centeredOn(item: item.id, target: .item(id: support)))
                }
            }
            if item.kind == .deskChair, let desk = nearest(to: item, among: desks)?.item,
                itemScoped || scoped.contains(desk.id)
            {
                result.append(.seatedAt(item: item.id, desk: desk.id))
            }
            if item.kind == .sideTable || item.kind == .nightstand,
                let seat = nearest(to: item, among: seats), seat.gap <= besideReach + 1e-9,
                itemScoped || scoped.contains(seat.item.id)
            {
                let offset = item.position - seat.item.position
                let side: Relationship.Side = offset.dot(seat.item.footprint.right) >= 0 ? .right : .left
                result.append(.beside(item: item.id, target: .item(id: seat.item.id), side: side, gapRange: nil))
            }
        }

        for rug in layout.items where rug.kind == .rug {
            let area = Polygon(vertices: rug.footprint.corners)
            let members = layout.items.filter { item in
                item.mount == .floor && item.kind.occupiesFloor
                    && (scoped.contains(rug.id) || scoped.contains(item.id))
                    && area.clipped(to: item.footprint.shape).area > 1e-9
            }
            guard !members.isEmpty else { continue }
            result.append(.onRug(items: members.map(\.id), rug: rug.id, legs: .front))
        }
        return result
    }
}
