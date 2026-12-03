import Foundation

/// Prototype readings for the mid-century modern profile's targets, measured against plain layouts before any becomes a
/// `TendencyMeasure`. None is read by a profile, a rule, the solver or a report. Each returns `nil` when it has nothing
/// to measure.
///
/// - `naturalFocusShare`: of the conversation, media and reading zones that hold a floor lounge seat and name a focal
///   point, the share whose focal point is a window or a fireplace.
/// - `storageWalls`: the walls that case pieces (bookshelf, dresser, sideboard, console table, TV stand, wardrobe)
///   stand against, plus the case pieces that stand against no wall; `nil` with fewer than two case pieces, since one
///   piece always reads 1.
/// - `casesUnderWindows`: the case pieces standing against a wall, overlapping a window of that wall along it, with
///   their top at or below the window's sill; `nil` with no case piece or no window.
/// - `lowCaseShare`: the share of case pieces whose top is at most `lowCaseTop`; `nil` with no case piece.
/// - `diningGap`: the least distance between the footprint of a dining table or dining chair and that of a lounge seat;
///   `nil` unless the layout holds both.
/// - `zonesCrossed`: the zones whose hull (the convex hull of the footprints of their floor items, rugs aside, with at
///   least two items) a main route between two entries runs through for more than `routeInCorridorAcceptable`; `nil`
///   with fewer than two entries or no such zone.
/// - `islandRugShare`: the share of rugs that lie under a lounge seat or coffee table and stand at least
///   `floatedWallClearance` from every wall; `nil` with no rug.
/// - `groupsOnRugs`: the share of seating groups (as `seatingGroups` joins seats) with a rug under one of their seats;
///   `nil` with no lounge seat.
/// - `dividers`: the sofas, loveseats, sectionals, sideboards, console tables and bookshelves standing
///   `floatedWallClearance` from every wall with a floor item of another zone behind their back, within
///   `dividerReach` and no further to either side than half their width plus `dividerSideSlack`; `nil` unless two
///   zones hold floor items.
/// - `furnishedZones`: the zones holding at least two floor items, rugs aside.
/// - `floorItemsPerTenSquareMeters`: the floor items, rugs aside, per 10 m² of the outline.
enum CandidateTendencies {
    static let caseKinds: Set<FurnitureKind> = [.bookshelf, .dresser, .sideboard, .consoleTable, .tvStand, .wardrobe]
    static let dividerKinds: Set<FurnitureKind> = [.sofa, .loveseat, .sectional, .sideboard, .consoleTable, .bookshelf]
    /// 0.80 m (31½″): the Herman Miller 1948 basic case was 24″ high; this allows a case on legs. Interpretation.
    static let lowCaseTop = 0.80
    /// 3.0 m: how far behind a divider's back another zone's piece may stand. Interpretation.
    static let dividerReach = 3.0
    /// 0.5 m. Interpretation.
    static let dividerSideSlack = 0.5

    static func measure(_ layout: Layout, in room: PreparedRoom) -> [String: Double?] {
        let input = TendencyInput(layout: layout, room: room)
        return [
            "naturalFocusShare": naturalFocusShare(input),
            "storageWalls": storageWalls(input),
            "casesUnderWindows": casesUnderWindows(input),
            "lowCaseShare": lowCaseShare(input),
            "diningGap": diningGap(input),
            "zonesCrossed": zonesCrossed(input),
            "islandRugShare": islandRugShare(input),
            "groupsOnRugs": groupsOnRugs(input),
            "dividers": dividers(input),
            "furnishedZones": Double(furnishedZones(input).count),
            "floorItemsPerTenSquareMeters": input.area > 1e-12
                ? Double(input.floorItems.count) / input.area * 10 : nil,
        ]
    }

    static func naturalFocusShare(_ input: TendencyInput) -> Double? {
        let room = input.room.room
        let purposes: Set<ZonePurpose> = [.conversation, .media, .reading]
        let zones = input.layout.zones.filter { zone in
            purposes.contains(zone.purpose) && zone.focalPoint != nil
                && input.loungeSeats.contains { $0.zoneID == zone.id }
        }
        let natural = zones.filter { zone in
            switch zone.focalPoint {
            case .opening(let id): room.opening(id)?.kind == .window
            case .feature(let id): room.fixedFeature(id)?.kind == .fireplace
            default: false
            }
        }
        return TendencyInput.share(natural.count, of: zones.count)
    }

    static func cases(_ input: TendencyInput) -> [PlacedItem] {
        input.floorItems.filter { caseKinds.contains($0.kind) }
    }

    /// The first wall, in room order, that `item` stands against.
    static func wallBehind(_ item: PlacedItem, _ input: TendencyInput) -> Wall? {
        input.room.room.walls.first { RoomDirections.isAgainst(item, $0, constants: input.constants) }
    }

    static func storageWalls(_ input: TendencyInput) -> Double? {
        let cases = cases(input)
        guard cases.count >= 2 else { return nil }
        var walls = Set<String>()
        var loose = 0
        for item in cases {
            if let wall = wallBehind(item, input) { walls.insert(wall.id) } else { loose += 1 }
        }
        return Double(walls.count + loose)
    }

    static func casesUnderWindows(_ input: TendencyInput) -> Double? {
        let room = input.room.room
        let cases = cases(input)
        let windows = room.openings.filter { $0.kind == .window }
        guard !cases.isEmpty, !windows.isEmpty else { return nil }
        let under = cases.filter { item in
            guard let wall = wallBehind(item, input) else { return false }
            let direction = (wall.segment.b - wall.segment.a).normalized
            let along = item.footprint.corners.map { ($0 - wall.segment.a).dot(direction) }
            let low = along.min() ?? 0
            let high = along.max() ?? 0
            let top = item.elevation + item.size.height
            return windows.contains { window in
                window.wallID == wall.id && window.offset < high && window.offset + window.width > low
                    && top <= window.sillHeight + 1e-9
            }
        }
        return Double(under.count)
    }

    static func lowCaseShare(_ input: TendencyInput) -> Double? {
        let cases = cases(input)
        let low = cases.filter { $0.elevation + $0.size.height <= lowCaseTop + 1e-9 }
        return TendencyInput.share(low.count, of: cases.count)
    }

    static func diningGap(_ input: TendencyInput) -> Double? {
        let dining = input.floorItems.filter { $0.kind == .diningTable || $0.kind == .diningChair }
        guard !dining.isEmpty, !input.loungeSeats.isEmpty else { return nil }
        var least = Double.infinity
        for a in dining {
            for b in input.loungeSeats { least = min(least, a.footprint.shape.distance(to: b.footprint.shape)) }
        }
        return least
    }

    /// Each zone holding at least two floor items, rugs aside, with the hull of their footprints, in the layout's zone
    /// order.
    static func furnishedZones(_ input: TendencyInput) -> [(zone: Zone, hull: ConvexShape)] {
        input.layout.zones.compactMap { zone in
            let members = input.floorItems.filter { $0.zoneID == zone.id }
            guard members.count >= 2 else { return nil }
            return (zone, ConvexShape.hull(of: members.flatMap(\.footprint.corners)))
        }
    }

    static func zonesCrossed(_ input: TendencyInput) -> Double? {
        let zones = furnishedZones(input)
        let context = RuleContext(prepared: input.room, layout: input.layout)
        let entries = context.entries
        guard entries.count >= 2, !zones.isEmpty else { return nil }
        var routes: [[Vec2]] = []
        for a in entries.indices {
            for b in entries.indices where b > a {
                if let route = context.mainRoute(from: entries[a], to: entries[b]) { routes.append(route) }
            }
        }
        let limit = input.constants.routeInCorridorAcceptable.upperBound
        func lengthInside(_ hull: ConvexShape, _ route: [Vec2]) -> Double {
            var length = 0.0
            for index in route.indices.dropLast() {
                length += hull.lengthInside(Segment(a: route[index], b: route[index + 1]))
            }
            return length
        }
        let crossed = zones.filter { zone in
            routes.contains { lengthInside(zone.hull, $0) > limit + 1e-9 }
        }
        return Double(crossed.count)
    }

    static func rugsUnder(_ items: [PlacedItem], _ input: TendencyInput) -> [PlacedItem] {
        input.items.filter { rug in
            rug.kind == .rug && items.contains { rug.footprint.shape.overlaps($0.footprint.shape) }
        }
    }

    static func islandRugShare(_ input: TendencyInput) -> Double? {
        let rugs = input.items.filter { $0.kind == .rug }
        let anchors = input.loungeSeats + input.floorItems.filter { $0.kind == .coffeeTable }
        let walls = input.room.room.walls
        let islands = rugsUnder(anchors, input).filter {
            SpaceTendencies.isFloated($0, walls: walls, constants: input.constants)
        }
        return TendencyInput.share(islands.count, of: rugs.count)
    }

    static func groupsOnRugs(_ input: TendencyInput) -> Double? {
        let seats = input.loungeSeats
        guard !seats.isEmpty else { return nil }
        let reach = input.constants.conversationDistanceAcceptable.upperBound
        var parent = Array(seats.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index { index = parent[index] }
            return index
        }
        for a in seats.indices {
            for b in seats.indices where b > a && seats[a].position.distance(to: seats[b].position) <= reach + 1e-9 {
                parent[root(b)] = root(a)
            }
        }
        let groups = Dictionary(grouping: seats.indices, by: root).values
        let onRugs = groups.filter { !rugsUnder($0.map { seats[$0] }, input).isEmpty }
        return TendencyInput.share(onRugs.count, of: groups.count)
    }

    static func dividers(_ input: TendencyInput) -> Double? {
        let zoned = Set(input.floorItems.compactMap(\.zoneID))
        guard zoned.count >= 2 else { return nil }
        let walls = input.room.room.walls
        let candidates = input.floorItems.filter {
            dividerKinds.contains($0.kind) && $0.zoneID != nil
                && SpaceTendencies.isFloated($0, walls: walls, constants: input.constants)
        }
        let found = candidates.filter { item in
            let forward = item.footprint.forward
            let right = item.footprint.right
            return input.floorItems.contains { other in
                guard let zone = other.zoneID, zone != item.zoneID else { return false }
                let offset = other.position - item.position
                let ahead = offset.dot(forward)
                return ahead < -item.size.depth / 2 && offset.length <= dividerReach
                    && abs(offset.dot(right)) <= item.size.width / 2 + dividerSideSlack
            }
        }
        return Double(found.count)
    }
}
