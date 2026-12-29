import Foundation

/// Standing one piece on another, or on a built-in (decisions 1830 and 1843): what may stand on what, what the studio
/// offers, and how high a stack may go. What rests on what is `Resting.supports`' and `Resting.builtIns`' to say; nothing
/// here is stored in a layout.
public enum Stacking {
    /// The kinds that belong on a piece, never on the floor.
    public static let needsSupport: Set<FurnitureKind> = [.tableLamp, .tv]

    /// The kinds the studio never offers to stand something on: those with no level top. Seats, beds and cribs are
    /// offered, at their seat's height (decision 1873). `EditApplier` refuses only what `canStand` does.
    public static let neverOffered: Set<FurnitureKind> = [
        .rug, .floorLamp, .tableLamp, .wallLamp, .ceilingLight, .tv, .plant, .wallArt, .mirror,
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

    // MARK: Seats and mattresses (decisions 1871 to 1875)

    /// How high a seat is above the floor when nobody has said: 0.4572 m (18″), a common height of a sofa's, an
    /// armchair's or a dining chair's seat. Source: interpretation (decision 1871).
    public static let seatHeight = 0.4572

    /// How high the top of a bed's mattress is when nobody has said: 0.635 m (25″). Source: interpretation (decision
    /// 1871).
    public static let mattressHeight = 0.635

    /// How high the top of a crib's mattress is when nobody has said: 0.4572 m (18″), between a crib's lowest and
    /// highest settings. Source: interpretation (decision 1871).
    public static let cribMattressHeight = 0.4572

    /// The kinds things stand on at a seat's or a mattress's height, below their top. A bench and an ottoman are level,
    /// so things stand on their top.
    public static let seatKinds: Set<FurnitureKind> = [
        .sofa, .loveseat, .sectional, .armchair, .deskChair, .diningChair, .bed, .crib,
    ]

    /// The seat height `item` takes when something is first stood on it, never above its own height; `nil` for a kind
    /// that is no seat or bed.
    public static func defaultSeatHeight(of item: PlacedItem) -> Double? {
        guard seatKinds.contains(item.kind) else { return nil }
        let usual =
            switch item.kind {
            case .bed: mattressHeight
            case .crib: cribMattressHeight
            default: seatHeight
            }
        return min(usual, item.size.height)
    }

    /// How high above the floor what a person stands on `support` stands: its seat when it has a `seatHeight`, else its
    /// top.
    public static func level(of support: PlacedItem) -> Double {
        support.elevation + (support.seatHeight ?? support.size.height)
    }

    /// How high above the floor `rider` stands when it rests on `support`: `level(of:)` for an item a person placed.
    /// Any other reads the support's top, as it did before seats held things, so nothing the designer, solver or critic
    /// places rests on a seat (decision 1874).
    public static func level(of support: PlacedItem, under rider: PlacedItem) -> Double {
        rider.placedBy == .user ? level(of: support) : top(of: support)
    }

    /// How high an item stood on `support` now would stand: a seat with no height yet takes `defaultSeatHeight(of:)`.
    static func levelOffered(by support: PlacedItem) -> Double {
        support.elevation + (support.seatHeight ?? defaultSeatHeight(of: support) ?? support.size.height)
    }

    /// How deep the back of a seat is, or a bed's or crib's headboard, when no model shows it: 0.2 m and 0.08 m, never
    /// above a quarter of its depth. Source: interpretation (decision 1877).
    public static func defaultBackDepth(of seat: PlacedItem) -> Double {
        min(seat.kind == .bed || seat.kind == .crib ? 0.08 : 0.2, seat.size.depth / 4)
    }

    /// Where `rider`, asked to stand on `seat` with its center at `center`, stands clear of the seat's back: moved
    /// straight forward until its rear edge is `backDepth` in front of the seat's rear. It stays at `center` when it is
    /// clear already, and when no place on the seat between the back and the front edge is deep enough for it (decision
    /// 1880).
    public static func clearOfBack(_ rider: PlacedItem, at center: Vec2, on seat: PlacedItem, backDepth: Double) -> Vec2
    {
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: seat.yawDegrees)
        var footprint = rider.footprint
        footprint.center = center
        let reaches = footprint.corners.map { ($0 - seat.position).dot(forward) }
        guard let rear = reaches.min(), let front = reaches.max() else { return center }
        let shift = backDepth - seat.size.depth / 2 - rear
        guard shift > 1e-9, front + shift <= seat.size.depth / 2 + 1e-9 else { return center }
        return center + forward * shift
    }

    /// Whether `item`, raised by `rise`, would reach more than `containmentTolerance` above the ceiling over it: its
    /// closet's, else the room's highest point.
    public static func passesCeiling(_ item: PlacedItem, raisedBy rise: Double = 0, in room: PreparedRoom) -> Bool {
        top(of: item) + rise > ceiling(over: item, in: room.room).height + room.constants.containmentTolerance + 1e-9
    }

    /// The ceiling over `item`: that of the closet it stands in, with the closet, else the room's highest point.
    private static func ceiling(over item: PlacedItem, in room: Room) -> (height: Double, closet: Closet?) {
        let closet = ClosetRegions.closetID(of: item, in: room).flatMap { room.closet($0) }
        return (closet?.ceilingHeight ?? room.ceilingPeakHeight ?? room.ceilingHeight, closet)
    }

    /// The ceiling `item`'s top is above, by more than `containmentTolerance`, and by how much; with the closet when it
    /// stands in one. `nil` for an item under its ceiling, and for a ceiling light, which `surfaceSupported` holds to the
    /// ceiling. No rule reads it (decision 1999).
    public static func ceilingPassed(by item: PlacedItem, in room: Room) -> (
        height: Double, depth: Double, closet: Closet?
    )? {
        guard item.kind != .ceilingLight else { return nil }
        let ceiling = ceiling(over: item, in: room)
        let depth = top(of: item) - ceiling.height
        guard depth > RuleConstants.standard.containmentTolerance + 1e-9 else { return nil }
        return (ceiling.height, depth, ceiling.closet)
    }

    /// Where an item asked for at `point` stands on a support with this footprint: there when that is over the support,
    /// else at the support's center.
    public static func landing(at point: Vec2, on support: OrientedBox) -> Vec2 {
        support.shape.contains(point) ? point : support.center
    }

    /// The share of `item`'s footprint that a support with this footprint holds with the item's center at `position`.
    public static func shareHeld(of item: PlacedItem, at position: Vec2, by support: OrientedBox) -> Double {
        var footprint = item.footprint
        footprint.center = position
        let area = item.size.width * item.size.depth
        guard area > 0 else { return 0 }
        return Polygon(vertices: support.corners).clipped(to: footprint.shape).area / area
    }

    // MARK: Built-ins (decision 1843)

    /// The kinds of built-in with a level top a piece may stand on.
    public static let builtInKinds: Set<FixedFeature.Kind> = [.baseCabinet, .island, .tallCabinet, .shelving, .builtIn]

    /// Whether things stand on `feature`: one of `builtInKinds` that does not hang (`FixedFeature.hangs`),
    /// so not a floating shelf. A counter drawn as a slab over its cabinets blocks the floor and does.
    public static func holdsThings(_ feature: FixedFeature) -> Bool {
        builtInKinds.contains(feature.kind) && !feature.hangs
    }

    /// What an item asked to stand on `feature`, which does not hold things, is told it is.
    static func builtInWords(_ feature: FixedFeature) -> String {
        feature.hangs ? "hung on a wall" : "built in, with no top to stand things on"
    }

    /// The built-ins that hold things where `point` lies: the closet's it is in, else the room's own.
    static func builtIns(around point: Vec2, in room: Room) -> [FixedFeature] {
        fixedFeatures(around: point, in: room).filter(holdsThings)
    }

    /// The hung built-in `item` runs up into, such as a wall cabinet over a counter, and how far its top passes that
    /// built-in's bottom: the one it passes furthest, a tie going to the lower ID (decision 1854). `nil` for an item that
    /// `canStand` refuses, and where nobody has said how high the built-in hangs. No rule reads it.
    public static func builtInAbove(_ item: PlacedItem, in room: Room) -> (feature: FixedFeature, depth: Double)? {
        guard canStand(item) else { return nil }
        let tolerance = RuleConstants.standard.containmentTolerance
        let shape = item.footprint.shape
        return fixedFeatures(around: item.position, in: room).compactMap { feature in
            let depth = top(of: item) - feature.bottom
            guard feature.isOverhead, item.elevation < feature.top, depth > tolerance,
                let overlap = shape.minimumTranslation(awayFrom: feature.footprint.shape), overlap.length > tolerance
            else { return nil }
            return (feature: feature, depth: depth)
        }.min { a, b in
            abs(a.depth - b.depth) > 1e-9 ? a.depth > b.depth : a.feature.id < b.feature.id
        }
    }

    /// Every fixed feature where `point` lies, as `ClosetRegions` tells an item's closet.
    private static func fixedFeatures(around point: Vec2, in room: Room) -> [FixedFeature] {
        guard let closets = room.closets, !closets.isEmpty else { return room.fixedFeatures }
        guard let closet = closets.first(where: { $0.polygon.contains(point) }) else { return room.fixedFeatures }
        return closet.fixedFeatures ?? []
    }

    /// Whether `feature`'s top is open at `point`: over it, with nothing higher built over it there that stands on the
    /// floor. A cabinet under a separate counter, as MagicPlan draws one, is not.
    static func isOpen(_ feature: FixedFeature, at point: Vec2, in room: Room) -> Bool {
        feature.footprint.shape.contains(point)
            && !fixedFeatures(around: point, in: room).contains {
                $0.id != feature.id && !$0.hangs && $0.top > feature.top + 1e-9 && $0.footprint.shape.contains(point)
            }
    }

    /// The highest built-in open at `point`, the lower ID on a tie; `nil` when none holds things there.
    public static func builtIn(at point: Vec2, in room: Room) -> FixedFeature? {
        builtIns(around: point, in: room).filter { isOpen($0, at: point, in: room) }
            .min { $0.top > $1.top + 1e-9 || (abs($0.top - $1.top) <= 1e-9 && $0.id < $1.id) }
    }

    /// Whether the studio offers `feature` to stand `item` on, asked for at `point`: it holds things, is open where the
    /// item would stand, and holds at least `leastShareHeld` of it together with those beside it at the same height, so a
    /// TV wider than one cabinet of a run is offered it.
    public static func isOffered(_ feature: FixedFeature, to item: PlacedItem, at point: Vec2, in room: Room) -> Bool {
        guard holdsThings(feature) else { return false }
        let landing = landing(at: point, on: feature.footprint)
        guard isOpen(feature, at: landing, in: room) else { return false }
        let level = builtIns(around: landing, in: room).filter {
            abs($0.top - feature.top) <= RuleConstants.standard.restingTolerance
        }
        return level.map { shareHeld(of: item, at: landing, by: $0.footprint) }.reduce(0, +) >= leastShareHeld - 1e-9
    }

    /// The footprint of what `supportID` names, an item of the layout or else a built-in of the room or a closet.
    public static func footprint(of supportID: String, in layout: Layout, room: Room) -> OrientedBox? {
        layout.item(supportID)?.footprint ?? room.placedFeature(supportID)?.footprint
    }

    /// Whether the studio offers `support` to stand `item` on, asked for at `point`: a piece with a level top, a
    /// seat or a bed, that holds at least `leastShareHeld` of the item.
    public static func isOffered(_ support: PlacedItem, to item: PlacedItem, at point: Vec2) -> Bool {
        support.id != item.id && canStand(support) && !neverOffered.contains(support.kind)
            && shareHeld(of: item, at: landing(at: point, on: support.footprint), by: support.footprint)
                >= leastShareHeld - 1e-9
    }

    /// What is under a pointer that asks to stand an item.
    public enum Target: Sendable, Equatable {
        case nothingUnder
        /// Pieces, but none that is offered; why the highest is not, in words.
        case unsuitable(String)
        case support(String)
    }

    /// The highest piece or built-in under `pointer`, a seat counted at its seat, that is offered to `item`, asked for
    /// with its center at `position`; so a table with a lamp on it is found through the lamp, and a counter through the
    /// stool under it. Rugs, ceiling lights and items on a wall are not under it, nor are `excluded` items, nor what is
    /// built in and holds nothing.
    public static func target(
        at pointer: Vec2, for item: PlacedItem, centeredAt position: Vec2, among items: [PlacedItem], in room: Room,
        excluding excluded: Set<String> = []
    ) -> Target {
        var under = items.filter {
            !excluded.contains($0.id) && canStand($0) && $0.footprint.shape.contains(pointer)
        }.map { support in
            (
                id: support.id, top: levelOffered(by: support), hasTop: !neverOffered.contains(support.kind),
                isOffered: isOffered(support, to: item, at: position)
            )
        }
        let isItem = Set(items.map(\.id))
        under += builtIns(around: pointer, in: room).filter {
            isOpen($0, at: pointer, in: room) && !isItem.contains($0.id)
        }
        .sorted { $0.id < $1.id }
        .map { (id: $0.id, top: $0.top, hasTop: true, isOffered: isOffered($0, to: item, at: position, in: room)) }
        let ranked = under.enumerated().sorted { a, b in
            abs(a.element.top - b.element.top) > 1e-9 ? a.element.top > b.element.top : a.offset < b.offset
        }.map(\.element)
        guard let highest = ranked.first else { return .nothingUnder }
        if let support = ranked.first(where: \.isOffered) { return .support(support.id) }
        // A piece that would do but for its size says more than the lamp on it.
        if let small = ranked.first(where: \.hasTop) {
            return .unsuitable("\(item.id) is too big to stand on \(small.id).")
        }
        return .unsuitable("Nothing stands on \(highest.id).")
    }

    /// A piece or a built-in an item could stand on, for a menu.
    public struct Choice: Sendable, Equatable {
        public var supportID: String
        public var isBuiltIn = false
        /// Why the item cannot stand there, in words; `nil` when it can.
        public var refusal: String?
    }

    /// The pieces `itemID` could stand on, for its menu: those offered, less any that rests on it, those under it first,
    /// the one it covers most before the others, then in layout order. One `EditApplier` refuses, because it is locked
    /// or the stack would pass the ceiling, is listed with the reason. What it stands on now is always listed. The
    /// built-ins of the room and its closets follow in the same way (decision 1843), less one another built-in would be
    /// read as holding the item in place of, such as the second of two that overlap. Empty for an item that stands on
    /// nothing (`canStand`).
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
            (index: index, support: support, held: shareHeld(of: item, at: item.position, by: support.footprint))
        }
        .sorted { a, b in abs(a.held - b.held) > 1e-9 ? a.held > b.held : a.index < b.index }
        func refusal(on supportID: String) -> (words: String?, layout: Layout?) {
            let result = EditApplier.apply(
                [.stand(itemID: itemID, on: supportID)], to: layout, in: room, turnsFreely: true,
                placesInClosets: true)
            let words =
                result.refused.first?.message
                ?? result.issues.first.map { "That leaves the layout invalid: \($0.problem)" }
            return (words, result.layout)
        }
        let pieces = ranked.map { entry in
            Choice(
                supportID: entry.support.id,
                refusal: entry.support.id == current ? nil : refusal(on: entry.support.id).words)
        }

        let isItem = Set(layout.items.map(\.id))
        let onBuiltIn = Resting.builtIns(under: layout.items, in: room.room, tolerance: tolerance)[itemID]
        let builtIns = room.room.allFixedFeatures.enumerated().filter { _, feature in
            !isItem.contains(feature.id)
                && (feature.id == onBuiltIn || isOffered(feature, to: item, at: item.position, in: room.room))
        }.map { index, feature in
            (index: index, id: feature.id, held: shareHeld(of: item, at: item.position, by: feature.footprint))
        }
        .sorted { a, b in abs(a.held - b.held) > 1e-9 ? a.held > b.held : a.index < b.index }
        return pieces
            + builtIns.compactMap { entry in
                guard entry.id != onBuiltIn else {
                    return Choice(supportID: entry.id, isBuiltIn: true, refusal: nil)
                }
                let asked = refusal(on: entry.id)
                if asked.words == nil, let stood = asked.layout,
                    Resting.builtIns(under: stood.items, in: room.room, tolerance: tolerance)[itemID] != entry.id
                {
                    return nil
                }
                return Choice(supportID: entry.id, isBuiltIn: true, refusal: asked.words)
            }
    }
}
