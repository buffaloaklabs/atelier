import Foundation

/// Everything a rule measures, derived once from a validated room and layout.
///
/// Rules share the measuring helpers here rather than each rebuilding geometry: footprints, the clearance field, the
/// entries and access points, sweeps to the nearest obstacle, and routes between entries and access points.
///
/// ## Reaching an item (spec section 6)
///
/// Routes run on a `ClearanceField` of the room with floor-occupying footprints and floor-blocking features as
/// obstacles. It is built once, on first use, and every route from one entry comes from one bottleneck search, cached.
///
/// - **Entries.** A route starts at the widest cell within half a walkway (0.305 m) of the doorway's center: the
///   person stands in the doorway and steps in. The wall across every door and passage opening is left out of the
///   field for every route, not only for routes from that entry; a route can gain at most the doorway's own clearance
///   by passing another entry, and cells outside the room still have none.
/// - **Stage one.** An item's use zone is the rectangle along its accessed edge, as long as the edge and
///   `accessZoneDepth` deep, clipped to the room; its grown form is every cell whose center lies within half a walkway
///   of it. The walkway from the entry arrives when it reaches a cell of the grown zone with a measured width of at
///   least `minimumPassageWidth`.
/// - **Stage two.** From the arrival cells to the access point, the route may narrow to `sidleWidth`, but only through
///   cells of the grown zone. The access point is snapped to the widest cell of the grown zone within half the
///   sidle width of it.
///
/// ## Widths
///
/// A measured width is twice the smallest refined clearance along the route (see `ClearanceField`). The spec's
/// "plus half a cell" is not added: the refined clearance already corrects the sampling error (exactly for walls
/// parallel to an axis), and adding half a cell on top would read a 0.60 m gap as 0.625 m. Without the refinement the
/// spec's estimate would read a 0.62 m corridor as 0.605 m at some offsets, failing the 0.61 m walkway. Measured widths
/// are within ± half a cell (2.5 cm) of the true width.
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
    /// The side of a clearance-field cell: `constants.gridCellSize` when it lies in 0.01…0.25 m, else 0.05 m.
    public let cellSize: Double
    /// The doors and passages, in room order; closet doors and windows are not entries.
    public let entries: [Opening]
    public let accessPoints: [AccessPoint]

    private let barriers: [Barrier]
    private let paths: PathCache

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

        let cellSize = (0.01...0.25).contains(constants.gridCellSize) ? constants.gridCellSize : 0.05
        self.cellSize = cellSize
        let entries = room.openings.filter { $0.kind == .door || $0.kind == .passage }
        self.entries = entries
        let doorways = entries.compactMap { $0.segment(in: room) }
        let obstacles = self.obstacles
        self.paths = PathCache {
            ClearanceField(outline: outline, obstacles: obstacles, openings: doorways, cellSize: cellSize)
        }

        let barriers =
            [Barrier(ownerID: nil, isWall: true, edges: outline.edges)]
            + blockingFeatures.map { Barrier(ownerID: $0.id, isWall: false, edges: $0.footprint.shape.edges) }
            + floorItems.map { Barrier(ownerID: $0.id, isWall: false, edges: $0.footprint.shape.edges) }
        self.barriers = barriers
        self.accessPoints = AccessPoint.points(for: layout.items, constants: constants) { edge, direction, itemID in
            sweep(edge, direction, barriers.filter { $0.ownerID != itemID })
        }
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

    /// The room's clearance field (see "Reaching an item"), built on first use.
    public var field: ClearanceField {
        paths.field
    }

    /// The main entry: the first door, or the first passage when there is no door.
    public var mainEntry: Opening? {
        entries.first { $0.kind == .door } ?? entries.first
    }

    /// How an entry reaches an access point: the widest walkway into the item's grown use zone, and, once a walkway
    /// of at least `walkway` arrives, the narrowest step from there to the access point inside the zone.
    public struct Reach: Sendable, Equatable {
        /// The measured width of the widest route from the entry into the grown use zone; 0 when none arrives.
        public var walkwayWidth: Double
        /// The measured width of the widest route inside the grown zone from the arrival cells to the access point;
        /// `nil` when the walkway does not arrive.
        public var stepWidth: Double?
        /// Whether both stages meet their widths.
        public var isReached: Bool
    }

    /// How `entry` reaches `accessPoint` with a walkway of `walkway` (by default `minimumPassageWidth`) and a last step
    /// of `sidleWidth` (see "Reaching an item").
    public func reach(from entry: Opening, to accessPoint: AccessPoint, walkway: Double? = nil) -> Reach {
        let walkway = walkway ?? constants.minimumPassageWidth
        guard let widths = widths(from: entry) else { return Reach(walkwayWidth: 0, stepWidth: nil, isReached: false) }
        let zone = grownZone(of: accessPoint)
        let field = self.field
        let widest = zone.cells.map { 2 * widths[$0] }.max() ?? 0
        let arrivals = zone.cells.filter { 2 * widths[$0] >= walkway - 1e-9 }
        guard !arrivals.isEmpty else { return Reach(walkwayWidth: widest, stepWidth: nil, isReached: false) }
        let step = stepWidth(from: arrivals, to: accessPoint, in: zone, field: field)
        return Reach(walkwayWidth: widest, stepWidth: step, isReached: step >= constants.sidleWidth - 1e-9)
    }

    /// Whether a walkway `width` wide leads from `entry` into `accessPoint`'s grown use zone and a step of
    /// `sidleWidth` from there to the access point.
    public func reaches(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> Bool {
        reach(from: entry, to: accessPoint, walkway: width).isReached
    }

    /// Whether a walkway `width` wide joins two entries.
    public func reaches(from entry: Opening, to other: Opening, width: Double) -> Bool {
        (widestPath(from: entry, to: other) ?? 0) >= width - 1e-9
    }

    /// The measured width of the widest walkway from `entry` into `accessPoint`'s grown use zone (stage one only), or
    /// `nil` when none reaches it.
    public func widestPath(from entry: Opening, to accessPoint: AccessPoint) -> Double? {
        let width = reach(from: entry, to: accessPoint, walkway: .infinity).walkwayWidth
        return width > 0 ? width : nil
    }

    /// The measured width of the widest walkway joining two entries, or `nil` when none does.
    public func widestPath(from entry: Opening, to other: Opening) -> Double? {
        guard let widths = widths(from: entry), let target = seed(of: other) else { return nil }
        let width = 2 * widths[target]
        return width > 0 ? width : nil
    }

    /// The access point of `zone` with the widest walkway from `entry`, and that width. Both `primaryWalkway` and
    /// `deadZone` reach a zone through this point.
    public func bestAccess(to zone: Zone, from entry: Opening) -> (point: AccessPoint, width: Double)? {
        accessPoints(reaching: zone).map { (point: $0, width: widestPath(from: entry, to: $0) ?? 0) }
            .max { $0.width < $1.width }
    }

    /// The route a walkway `width` wide takes from `entry` to where it arrives at `accessPoint`'s grown use zone (the
    /// arrival cell nearest the access point), as the points where it turns; `nil` when it does not arrive.
    public func walkway(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> [Vec2]? {
        guard let widths = widths(from: entry), let start = seed(of: entry) else { return nil }
        let zone = grownZone(of: accessPoint)
        let field = self.field
        guard
            let arrival = zone.cells.filter({ 2 * widths[$0] >= width - 1e-9 }).min(by: {
                field.center(of: $0).distance(to: accessPoint.position)
                    < field.center(of: $1).distance(to: accessPoint.position)
            })
        else { return nil }
        return field.route(from: start, to: arrival, minimumWidth: width)
    }

    /// The route a walkway `width` wide takes from one entry to another, or `nil`.
    public func walkway(from entry: Opening, to other: Opening, width: Double) -> [Vec2]? {
        guard let start = seed(of: entry), let end = seed(of: other) else { return nil }
        return field.route(from: start, to: end, minimumWidth: width)
    }

    /// The part of `shape` inside the room.
    public func clippedToRoom(_ shape: ConvexShape) -> Polygon {
        outline.clipped(to: shape)
    }

    // MARK: - Path internals

    /// The cell a route from `entry` starts at: the widest cell within half a walkway of the doorway's center.
    private func seed(of entry: Opening) -> Int? {
        guard let doorway = entry.segment(in: room)?.midpoint else { return nil }
        return field.snap(doorway, within: constants.minimumPassageWidth / 2)
    }

    /// For every cell, half the width of the widest route to it from `entry`; cached per entry.
    private func widths(from entry: Opening) -> [Double]? {
        paths.widths(for: entry.id) {
            seed(of: entry).map { field.bottleneck(from: [($0, field.width(ofCell: $0) / 2)]) }
        }
    }

    /// The cells of an access point's use zone, clipped to the room and grown by half a walkway; cached.
    private func grownZone(of accessPoint: AccessPoint) -> GrownZone {
        paths.zone(for: "\(accessPoint.itemID)/\(accessPoint.side.rawValue)") { computeGrownZone(of: accessPoint) }
    }

    private func computeGrownZone(of accessPoint: AccessPoint) -> GrownZone {
        let reach = constants.minimumPassageWidth / 2
        let zone = outline.clipped(to: accessPoint.useZone.shape)
        let bounds = BoundingBox(enclosing: zone.vertices)
        let grown = BoundingBox(
            min: bounds.min - Vec2(x: reach, z: reach), max: bounds.max + Vec2(x: reach, z: reach))
        let cells = field.cells(in: grown) { center in
            zone.vertices.count >= 3 && (zone.contains(center) || zone.distanceToBoundary(from: center) <= reach + 1e-9)
        }
        return GrownZone(cells: cells, members: Set(cells))
    }

    /// The measured width of the widest route inside `zone` from the arrival cells to the access point.
    private func stepWidth(from arrivals: [Int], to accessPoint: AccessPoint, in zone: GrownZone, field: ClearanceField)
        -> Double
    {
        guard
            let target = field.snap(
                accessPoint.position, within: constants.sidleWidth / 2, allowed: zone.members.contains)
        else { return 0 }
        let best = field.bottleneck(
            from: arrivals.map { ($0, field.width(ofCell: $0) / 2) }, allowed: zone.members.contains)
        return 2 * best[target]
    }
}

private struct GrownZone {
    var cells: [Int]
    var members: Set<Int>
}

/// The clearance field and each entry's bottleneck search, computed once per context on first use. Rules may run on
/// any thread, so access is locked.
private final class PathCache: @unchecked Sendable {
    private let lock = NSLock()
    private let build: @Sendable () -> ClearanceField
    private var builtField: ClearanceField?
    private var widthsByEntry: [String: [Double]?] = [:]
    private var zones: [String: GrownZone] = [:]

    init(build: @escaping @Sendable () -> ClearanceField) {
        self.build = build
    }

    var field: ClearanceField {
        lock.withLock {
            if let builtField { return builtField }
            let field = build()
            builtField = field
            return field
        }
    }

    func zone(for key: String, compute: () -> GrownZone) -> GrownZone {
        if let cached = lock.withLock({ zones[key] }) { return cached }
        let value = compute()
        lock.withLock { zones[key] = value }
        return value
    }

    func widths(for entryID: String, compute: () -> [Double]?) -> [Double]? {
        if let cached = lock.withLock({ widthsByEntry[entryID] }) { return cached }
        let value = compute()
        lock.withLock { widthsByEntry[entryID] = value }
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
