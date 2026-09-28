import Foundation

/// Everything a rule measures, derived once from a validated room and layout.
///
/// Rules share the measuring helpers here rather than each rebuilding geometry: footprints, the occupancy grid, the
/// entries and access points, sweeps to the nearest obstacle, and paths between entries and access points.
///
/// ## Paths
///
/// A path of width `w` runs on the occupancy grid (room minus floor-occupying footprints and floor-blocking features)
/// eroded by `w / 2`, so its centerline stays `w / 2` from every obstacle (spec section 6). Its ends are handled so a
/// person of that width can stand in a doorway and walk to stand at an access point:
///
/// - **Entry end.** The path starts at the free cell of the eroded grid nearest the doorway's center, within
///   `w / 2 + endpointStep`: the person stands in the doorway and takes one step in. The opening itself is never an
///   obstacle, and a doorway narrower than `w` does not narrow the path inside the room.
/// - **Access-point end.** The path must bring the person into the item's standing zone (the strip along the accessed
///   edge, grown by `w / 2` so a person arriving at its end counts, plus one cell for the grid's accuracy). From there the person may edge sideways, through
///   gaps as narrow as `sidleWidth`, but only inside that strip, to a spot within `endpointStep` of the access point.
///   This is how a person reaches the middle of a sofa past its coffee table, and why a gap narrower than `w`
///   elsewhere still blocks the path.
/// - **Plain points** (`reaches(from:to:width:)` with a `Vec2`): the path must reach the free cell nearest the point
///   within `w / 2 + endpointStep`.
///
/// The grid is good to about one cell (see `OccupancyGrid`), and errs toward narrower gaps.
public struct RuleContext: Sendable {
    public let room: Room
    public let layout: Layout
    public let constants: RuleConstants
    public let outline: Polygon
    /// Every item's footprint by ID.
    public let footprints: [String: OrientedBox]
    /// The items that occupy the floor (floor-mounted and not rugs), in layout order.
    public let floorItems: [PlacedItem]
    /// The footprints of `floorItems` and of the fixed features that block the floor.
    public let obstacles: [ConvexShape]
    /// The room minus `obstacles`, in cells of `constants.gridCellSize`.
    public let grid: OccupancyGrid
    /// The doors and passages, in room order; closet doors and windows are not entries.
    public let entries: [Opening]
    public let accessPoints: [AccessPoint]

    private let barriers: [Barrier]
    private let erodedGrids: [Double: OccupancyGrid]
    private let regions = RegionCache()

    public init(room: Room, layout: Layout, constants: RuleConstants = .standard) {
        self.room = room
        self.layout = layout
        self.constants = constants
        let outline = room.outlinePolygon
        self.outline = outline
        self.footprints = Dictionary(
            layout.items.map { ($0.id, $0.footprint) }, uniquingKeysWith: { first, _ in first })
        let floorItems = layout.items.filter(\.occupiesFloor)
        self.floorItems = floorItems
        let blockingFeatures = room.fixedFeatures.filter(\.blocksFloor)
        self.obstacles = floorItems.map(\.footprint.shape) + blockingFeatures.map(\.footprint.shape)

        var grid = OccupancyGrid(outline: outline, cellSize: constants.gridCellSize)
        for obstacle in obstacles {
            grid.block(obstacle)
        }
        self.grid = grid
        self.entries = room.openings.filter { $0.kind == .door || $0.kind == .passage }

        let barriers =
            [Barrier(ownerID: nil, isWall: true, edges: outline.edges)]
            + blockingFeatures.map { Barrier(ownerID: $0.id, isWall: false, edges: $0.footprint.shape.edges) }
            + floorItems.map { Barrier(ownerID: $0.id, isWall: false, edges: $0.footprint.shape.edges) }
        self.barriers = barriers
        self.accessPoints = AccessPoint.points(for: layout.items, constants: constants) { edge, direction, itemID in
            sweep(edge, direction, barriers.filter { $0.ownerID != itemID })
        }

        let widths = Array(Set(constants.pathWidthCandidates + [constants.minimumPassageWidth, constants.sidleWidth]))
        self.erodedGrids = Dictionary(uniqueKeysWithValues: zip(widths, grid.eroded(byEach: widths.map { $0 / 2 })))
    }

    // MARK: - Items, zones and walls

    public func items(in zone: Zone) -> [PlacedItem] {
        layout.items.filter { $0.zoneID == zone.id }
    }

    /// Where a zone's focal point is on the plan: an item's center, an opening's center, the middle of a feature's
    /// front (a fireplace's opening), or a point along a wall. `nil` when the zone has none or it names nothing.
    public func focalPosition(of zone: Zone) -> Vec2? {
        guard let focalPoint = zone.focalPoint else { return nil }
        switch focalPoint {
        case .item(let id):
            return layout.item(id)?.position
        case .opening(let id):
            return room.opening(id)?.segment(in: room)?.midpoint
        case .feature(let id):
            return room.fixedFeature(id)?.footprint.frontEdge.midpoint
        case .wallPoint(let wallID, let offset):
            return room.wall(wallID)?.segment.point(at: offset)
        }
    }

    /// The wall closest to the item's footprint, the gap between them (0 when they touch), and how far the item is
    /// turned from being parallel or perpendicular to that wall, in [0, 45] degrees. `nil` only for a room without
    /// walls, which validation rejects.
    public func nearestWall(to item: PlacedItem) -> (wall: Wall, gap: Double, angleDegrees: Double)? {
        let shape = item.footprint.shape
        let measured = room.walls.map { wall in (wall: wall, gap: distance(from: shape, to: wall.segment)) }
        guard let nearest = measured.min(by: { $0.gap < $1.gap }) else { return nil }
        return (nearest.wall, nearest.gap, misalignment(of: item.footprint.right, with: nearest.wall.segment.direction))
    }

    /// How far `edge` can move along `direction` (a unit vector) before it touches a wall, a floor-blocking feature or
    /// a floor-occupying item not in `ignoring`: the clear floor beyond the edge, swept across its whole length.
    public func clearDistance(from edge: Segment, direction: Vec2, ignoring: Set<String>) -> Double {
        sweep(edge, direction, barriers.filter { $0.ownerID.map { !ignoring.contains($0) } ?? true })
    }

    /// How far `edge` can move along `direction` before it touches a wall, or with `includingFeatures` a
    /// floor-blocking feature. Items are ignored.
    public func wallDistance(from edge: Segment, direction: Vec2, includingFeatures: Bool = false) -> Double {
        let features = Set(room.fixedFeatures.filter(\.blocksFloor).map(\.id))
        return sweep(
            edge, direction, barriers.filter { $0.isWall || (includingFeatures && features.contains($0.ownerID ?? "")) }
        )
    }

    /// The seats of `zone` a person lounges in: seating other than desk and dining chairs, in layout order.
    public func loungeSeats(in zone: Zone) -> [PlacedItem] {
        items(in: zone).filter { $0.kind.isLoungeSeat && $0.mount == .floor }
    }

    /// The zone's primary seat: its widest lounge seat, the first in layout order on a tie (usually the sofa).
    public func primarySeat(in zone: Zone) -> PlacedItem? {
        loungeSeats(in: zone).reduce(nil) { best, seat in
            guard let best, best.size.width >= seat.size.width else { return seat }
            return best
        }
    }

    /// The sofa, loveseat or sectional whose front faces `table` across its width: the table's center lies in front
    /// of the seat's front edge and within its width. The nearest such seat, or `nil`.
    public func sofa(facing table: PlacedItem) -> PlacedItem? {
        layout.items.filter { $0.kind.isSofa && $0.mount == .floor }
            .compactMap { sofa -> (sofa: PlacedItem, ahead: Double)? in
                let box = sofa.footprint
                let offset = table.position - box.frontEdge.midpoint
                let ahead = offset.dot(box.forward)
                guard ahead > 0, abs(offset.dot(box.right)) < sofa.size.width / 2 else { return nil }
                return (sofa, ahead)
            }
            .min { $0.ahead < $1.ahead }?.sofa
    }

    /// The item a zone is reached at: its largest floor-occupying item (the sofa of a media zone, the bed of a sleeping
    /// zone, the table of a dining zone), the first in layout order when areas are within 1 cm² of each other.
    public func mainItem(of zone: Zone) -> PlacedItem? {
        items(in: zone).filter(\.occupiesFloor).reduce(nil) { best, item in
            guard let best, best.footprint.shape.area + 1e-4 >= item.footprint.shape.area else { return item }
            return best
        }
    }

    /// Where a person walks to reach a zone: its main item's access points, or, when the main item has none (a dining
    /// table), the access points of the zone's other items (its chairs). Empty when the zone has neither.
    public func accessPoints(reaching zone: Zone) -> [AccessPoint] {
        guard let main = mainItem(of: zone) else { return [] }
        let own = accessPoints.filter { $0.itemID == main.id }
        guard own.isEmpty else { return own }
        let members = Set(items(in: zone).map(\.id))
        return accessPoints.filter { members.contains($0.itemID) }
    }

    /// The wall straight behind an item: the first wall hit by a ray from the middle of its back edge, pointing away
    /// from its front.
    public func wall(behind item: PlacedItem) -> Wall? {
        let box = item.footprint
        let start = box.backEdge.midpoint
        return room.walls.compactMap { wall -> (wall: Wall, distance: Double)? in
            rayHit(from: start, direction: -box.forward, segment: wall.segment).map { (wall, $0) }
        }
        .min { $0.distance < $1.distance }?.wall
    }

    /// The zone an item belongs to: its own `zoneID`, or else the first zone whose focal point is the item.
    public func zone(of item: PlacedItem) -> Zone? {
        if let id = item.zoneID, let zone = layout.zone(id) { return zone }
        return layout.zones.first { $0.focalPoint == .item(id: item.id) }
    }

    // MARK: - Paths

    /// The main entry: the first door, or the first passage when there is no door.
    public var mainEntry: Opening? {
        entries.first { $0.kind == .door } ?? entries.first
    }

    /// Whether a path `width` wide leads from `entry` to the free cell nearest `point` (see "Paths").
    public func reaches(from entry: Opening, to point: Vec2, width: Double) -> Bool {
        let eroded = erodedGrid(width)
        guard let region = region(from: entry, width: width),
            let target = eroded.nearestFreeCell(to: point, within: width / 2 + constants.endpointStep)
        else { return false }
        return region.contains(target)
    }

    /// Whether a path `width` wide leads from `entry` to a spot where a person can stand at `accessPoint`
    /// (see "Paths").
    public func reaches(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> Bool {
        arrival(from: entry, at: accessPoint, width: width) != nil
    }

    /// Whether a path `width` wide leads from one entry to another.
    public func reaches(from entry: Opening, to other: Opening, width: Double) -> Bool {
        guard let region = region(from: entry, width: width), let target = seed(of: other, width: width) else {
            return false
        }
        return region.contains(target)
    }

    /// The widest of `constants.pathWidthCandidates` for which `entry` reaches `accessPoint`, or `nil` when even the
    /// narrowest does not.
    public func widestPath(from entry: Opening, to accessPoint: AccessPoint) -> Double? {
        widest { reaches(from: entry, to: accessPoint, width: $0) }
    }

    /// The widest of `constants.pathWidthCandidates` for which a path joins the two entries, or `nil`.
    public func widestPath(from entry: Opening, to other: Opening) -> Double? {
        widest { reaches(from: entry, to: other, width: $0) }
    }

    /// The route a path `width` wide takes from `entry` to `accessPoint`, as the points where it turns, ending at the
    /// access point; `nil` when there is none.
    public func walkway(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> [Vec2]? {
        guard let start = seed(of: entry, width: width),
            let arrival = arrival(from: entry, at: accessPoint, width: width),
            let route = erodedGrid(width).path(from: start, to: arrival)
        else { return nil }
        return route + [accessPoint.position]
    }

    /// The route a path `width` wide takes from one entry to another, or `nil`.
    public func walkway(from entry: Opening, to other: Opening, width: Double) -> [Vec2]? {
        guard let start = seed(of: entry, width: width), let end = seed(of: other, width: width) else { return nil }
        return erodedGrid(width).path(from: start, to: end)
    }

    /// The part of `shape` inside the room.
    public func clippedToRoom(_ shape: ConvexShape) -> Polygon {
        outline.clipped(to: shape)
    }

    // MARK: - Path internals

    private func erodedGrid(_ width: Double) -> OccupancyGrid {
        erodedGrids[width] ?? grid.eroded(by: width / 2)
    }

    /// The cell a path `width` wide starts from at `entry`: the free cell of the eroded grid nearest the doorway's
    /// center, one step in.
    private func seed(of entry: Opening, width: Double) -> Vec2? {
        guard let doorway = entry.segment(in: room)?.midpoint else { return nil }
        return erodedGrid(width).nearestFreeCell(to: doorway, within: width / 2 + constants.endpointStep)
    }

    private func region(from entry: Opening, width: Double) -> ReachableSet? {
        regions.value(for: RegionKey(entryID: entry.id, width: width)) {
            seed(of: entry, width: width).map { erodedGrid(width).reachable(from: $0) }
        }
    }

    /// Where a path `width` wide from `entry` arrives at `accessPoint`'s standing zone, or `nil` when the person cannot
    /// then edge to the access point. The arrival is the reached cell in the grown zone closest to the access point.
    private func arrival(from entry: Opening, at accessPoint: AccessPoint, width: Double) -> Vec2? {
        guard let region = region(from: entry, width: width) else { return nil }
        let eroded = erodedGrid(width)
        if eroded.isFree(accessPoint.position) && region.contains(accessPoint.position) {
            return eroded.nearestFreeCell(to: accessPoint.position, within: 0)
        }
        let reach = width / 2 + constants.gridCellSize
        let grown = accessPoint.standingZone.expanded(front: reach, back: reach, left: reach, right: reach).shape
        let arrivals = region.points(inside: grown)
        guard !arrivals.isEmpty else { return nil }
        let sidle = erodedGrid(constants.sidleWidth)
        guard let spot = sidle.nearestFreeCell(to: accessPoint.position, within: constants.endpointStep),
            sidle.reachable(from: arrivals, within: grown).contains(spot)
        else { return nil }
        return arrivals.min { $0.distance(to: accessPoint.position) < $1.distance(to: accessPoint.position) }
    }

    /// The largest candidate width that passes `fits`, found by bisection (a wider path fits wherever a narrower one
    /// does not, give or take a cell).
    private func widest(_ fits: (Double) -> Bool) -> Double? {
        let candidates = constants.pathWidthCandidates.sorted()
        guard let first = candidates.first, fits(first) else { return nil }
        var low = 0
        var high = candidates.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if fits(candidates[middle]) {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return candidates[low]
    }
}

private struct RegionKey: Hashable {
    var entryID: String
    var width: Double
}

/// The flood fills from each entry at each width, computed once per context on first use. Rules may run on any
/// thread, so access is locked.
private final class RegionCache: @unchecked Sendable {
    private let lock = NSLock()
    private var cache: [RegionKey: ReachableSet?] = [:]

    func value(for key: RegionKey, compute: () -> ReachableSet?) -> ReachableSet? {
        if let cached = lock.withLock({ cache[key] }) { return cached }
        let value = compute()
        lock.withLock { cache[key] = value }
        return value
    }
}

/// Edges that stop a sweep: the room's walls, a blocking feature, or a floor item.
private struct Barrier: Sendable {
    var ownerID: String?
    var isWall: Bool
    var edges: [Segment]
}

/// How far `edge` moves along the unit vector `direction` before touching any barrier edge; `.infinity` when nothing is
/// in the way. Contacts behind the edge (negative distances) are ignored; touching counts as 0.
private func sweep(_ edge: Segment, _ direction: Vec2, _ barriers: [Barrier]) -> Double {
    var best = Double.infinity
    for barrier in barriers {
        for other in barrier.edges {
            for point in [edge.a, edge.b] {
                if let t = rayHit(from: point, direction: direction, segment: other) { best = min(best, t) }
            }
            for point in [other.a, other.b] {
                if let t = rayHit(from: point, direction: -direction, segment: edge) { best = min(best, t) }
            }
        }
    }
    return best
}

/// The distance along the ray from `point` in the unit `direction` to `segment`, or `nil` when the ray misses it or
/// runs along it.
private func rayHit(from point: Vec2, direction: Vec2, segment: Segment) -> Double? {
    let span = segment.b - segment.a
    let denominator = direction.cross(span)
    guard abs(denominator) > 1e-12 else { return nil }
    let offset = segment.a - point
    let t = offset.cross(span) / denominator
    let u = offset.cross(direction) / denominator
    guard u >= -1e-9, u <= 1 + 1e-9, t >= -1e-9 else { return nil }
    return max(t, 0)
}

/// The gap between a convex shape and a segment, 0 when they touch or cross.
func distance(from shape: ConvexShape, to segment: Segment) -> Double {
    if shape.contains(segment.a) || shape.contains(segment.b) { return 0 }
    if shape.edges.contains(where: { $0.intersects(segment) }) { return 0 }
    let fromCorners = shape.vertices.map { segment.distance(to: $0) }
    let fromEnds = shape.edges.flatMap { [$0.distance(to: segment.a), $0.distance(to: segment.b)] }
    return (fromCorners + fromEnds).min() ?? .infinity
}

/// How far `axis` is turned from being parallel or perpendicular to `reference`, in [0, 45] degrees.
func misalignment(of axis: Vec2, with reference: Vec2) -> Double {
    let angle = abs(atan2(axis.cross(reference), axis.dot(reference))) * 180 / .pi
    let folded = angle.truncatingRemainder(dividingBy: 90)
    return min(folded, 90 - folded)
}

extension FurnitureKind {
    /// Seating a person lounges in and faces from: every seat except the chairs pulled up to a desk or table.
    var isLoungeSeat: Bool {
        isSeating && self != .deskChair && self != .diningChair
    }

    /// A sofa for the rules that speak of "the sofa": sofas, loveseats and sectionals.
    var isSofa: Bool {
        self == .sofa || self == .loveseat || self == .sectional
    }
}
