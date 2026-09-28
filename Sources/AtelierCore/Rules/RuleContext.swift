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
/// - **Entries.** Walkways are measured inside the room (spec section 6, "Measuring widths"): a route starts at
///   `Opening.interiorPoint(in:)`, 0.30 m in from the middle of the opening, charged the exact clearance there, so the
///   doorway's own width does not limit it. The wall across every door and passage opening is left out of the field
///   for every route, so doorways stay open floor; cells outside the room still have no clearance.
/// - **Stage one.** An item's use zone is the rectangle along its accessed edge, as long as the edge and
///   `accessZoneDepth` deep, clipped to the room. Its grown form is every cell any part of whose square lies within
///   half a walkway of it, credited with the best clearance in the part within reach (see `grownZone(for:)`). The
///   walkway arrives when it reaches such a cell with a measured width of at least `minimumPassageWidth`. Arrival and
///   the reported width do not depend on where the item sits against the grid: a queen bed with 0.36 m beside a wall
///   reads 0.617 m at every offset, and the 0.438 m boundary for a dresser behind a 0.51 m gap reads 0.435–0.440 m.
/// - **Stage two.** From the arrival cells to the access point, the route may narrow to `sidleWidth`, but only through
///   cells of the grown zone. The access point is snapped to the widest cell of the grown zone within half the
///   sidle width of it.
///
/// ## Widths
///
/// A measured width is twice the smallest clearance a route is charged (see `ClearanceField`). The spec's "plus half a
/// cell" is not added: the refined clearance already corrects the sampling error (exactly for walls parallel to an
/// axis), and adding half a cell on top would read a 0.60 m gap as 0.625 m. Measured widths are within ± half a cell
/// (2.5 cm) of the true width in every case tried; the worst found were 1.7 cm wide (a gap between two obstacle corners
/// at 45°) and 1.8 cm narrow (a corridor at 30°), and corridors along the axes measure exactly.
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
            [Barrier(ownerID: nil, isWall: true, outline: outline.vertices)]
            + blockingFeatures.map { Barrier(ownerID: $0.id, isWall: false, outline: $0.footprint.shape.vertices) }
            + floorItems.map { Barrier(ownerID: $0.id, isWall: false, outline: $0.footprint.shape.vertices) }
        self.barriers = barriers
        let contact = Contact(constants)
        self.accessPoints = AccessPoint.points(for: layout.items, constants: constants) { edge, direction, itemID in
            sweep(edge, direction, barriers.filter { $0.ownerID != itemID }, contact: contact)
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

    /// The room's dominant wall direction, modulo 90°: the mean of the walls' directions weighted by their lengths,
    /// with each angle multiplied by four so that directions 90° apart agree. `nil` when the walls cancel out.
    public var dominantWallDirection: Vec2? {
        var sum = Vec2(x: 0, z: 0)
        for wall in room.walls {
            let span = wall.end - wall.start
            let angle = 4 * atan2(span.z, span.x)
            sum = sum + Vec2(x: cos(angle), z: sin(angle)) * span.length
        }
        guard sum.length > 1e-9 else { return nil }
        let angle = atan2(sum.z, sum.x) / 4
        return Vec2(x: cos(angle), z: sin(angle))
    }

    /// How far `edge` can move along `direction` (a unit vector pointing away from the item the edge belongs to)
    /// before it runs into a wall, a floor-blocking feature or a floor-occupying item not in `ignoring`: the clear
    /// floor beyond the edge, swept across its whole length.
    ///
    /// A barrier stops the edge only where the edge moves into it. One the edge touches, or has crossed by no more
    /// than `containmentTolerance`, stops it at once when the edge moves into it at more than `contactGrazingAngle`,
    /// so an item that `containment` accepts because it pokes a few millimeters into a wall is measured as if it stood
    /// flush; below that angle the barrier runs beside the edge and does not stop it (see `sweep`).
    public func clearDistance(from edge: Segment, direction: Vec2, ignoring: Set<String>) -> Double {
        sweep(
            edge, direction, barriers.filter { $0.ownerID.map { !ignoring.contains($0) } ?? true },
            contact: Contact(constants))
    }

    /// How far `edge` can move along `direction` before it runs into a wall, or with `includingFeatures` a
    /// floor-blocking feature. Items are ignored. Contact is judged as in `clearDistance(from:direction:ignoring:)`.
    public func wallDistance(from edge: Segment, direction: Vec2, includingFeatures: Bool = false) -> Double {
        let features = Set(room.fixedFeatures.filter(\.blocksFloor).map(\.id))
        return sweep(
            edge, direction,
            barriers.filter { $0.isWall || (includingFeatures && features.contains($0.ownerID ?? "")) },
            contact: Contact(constants))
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
    /// from its front. A wall the back edge has crossed by no more than `containmentTolerance` is the wall behind.
    public func wall(behind item: PlacedItem) -> Wall? {
        let box = item.footprint
        let start = box.backEdge.midpoint
        let contact = Contact(constants)
        // The outline runs counterclockwise from above (a negative signed area), so the room is on each wall's right.
        let side: Double = outline.signedArea < 0 ? 1 : -1
        return room.walls.compactMap { wall -> (wall: Wall, distance: Double)? in
            let along = wall.segment.direction
            let outward = Vec2(x: -along.z, z: along.x) * side
            return distance(from: start, along: -box.forward, to: wall.segment, into: outward, contact: contact)
                .map { (wall, $0) }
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

    /// The main entry: the room's `mainEntryID`, or else the first door, or the first passage when there is no door.
    public var mainEntry: Opening? {
        if let id = room.mainEntryID, let named = entries.first(where: { $0.id == id }) { return named }
        return entries.first { $0.kind == .door } ?? entries.first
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
        let key = "\(entry.id)|\(accessPoint.itemID)/\(accessPoint.side.rawValue)|\(walkway)"
        return paths.reach(for: key) { computeReach(from: entry, to: accessPoint, walkway: walkway) }
    }

    private func computeReach(from entry: Opening, to accessPoint: AccessPoint, walkway: Double) -> Reach {
        guard let widths = widths(from: entry) else { return Reach(walkwayWidth: 0, stepWidth: nil, isReached: false) }
        let zone = grownZone(of: accessPoint)
        let widest = 2 * zone.widest(widths)
        let arrivals = walkway.isFinite ? zone.arrivals(widths, atLeast: walkway / 2) : []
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
        let width = min(2 * widths[target.cell], 2 * target.value)
        return width > 0 ? width : nil
    }

    /// The access point of `zone` with the widest walkway from `entry`, and that width. Both `primaryWalkway` and
    /// `deadZone` reach a zone through this point.
    public func bestAccess(to zone: Zone, from entry: Opening) -> (point: AccessPoint, width: Double)? {
        // The first of the widest, with widths within 1e-9 tied, so rounding noise cannot pick the point.
        accessPoints(reaching: zone).map { (point: $0, width: widestPath(from: entry, to: $0) ?? 0) }
            .max { $0.width < $1.width - 1e-9 }
    }

    /// The route a walkway `width` wide takes from `entry` to where it arrives at `accessPoint`'s grown use zone (the
    /// arrival cell nearest the access point), as the points where it turns; `nil` when it does not arrive.
    public func walkway(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> [Vec2]? {
        guard let widths = widths(from: entry), let start = seed(of: entry)?.cell else { return nil }
        let zone = grownZone(of: accessPoint)
        let field = self.field
        // The arrival cell nearest the access point; distances within 1e-9 tie and the lower cell index wins, so the
        // route is the same wherever the room sits in the frame.
        let distances = zone.arrivals(widths, atLeast: width / 2).map {
            (cell: $0.cell, distance: field.center(of: $0.cell).distance(to: accessPoint.position))
        }
        guard
            let arrival = distances.min(by: {
                $0.distance < $1.distance - 1e-9 || (abs($0.distance - $1.distance) <= 1e-9 && $0.cell < $1.cell)
            })?.cell
        else { return nil }
        return field.route(from: start, to: arrival, minimumWidth: width)
    }

    /// The route a walkway `width` wide takes from one entry to another, or `nil`.
    public func walkway(from entry: Opening, to other: Opening, width: Double) -> [Vec2]? {
        guard let start = seed(of: entry)?.cell, let end = seed(of: other)?.cell else { return nil }
        return field.route(from: start, to: end, minimumWidth: width)
    }

    /// A route drawn on the plan to show why a way is too narrow: its turning points, where it is narrowest, which way
    /// it runs there, and its measured width.
    public struct WidestRoute: Sendable, Equatable {
        public var points: [Vec2]
        public var narrowest: Vec2
        /// The unit direction of the route at `narrowest`.
        public var direction: Vec2
        public var width: Double
    }

    /// The widest way from `entry` toward `accessPoint`, for drawing a failure. When the walkway does not arrive, it is
    /// the widest walkway into the grown use zone, and its width the walkway's; when the walkway arrives but the last
    /// step is too narrow, it runs on through the grown zone to the access point, and its width is the step's. The
    /// narrowest point is the route's cell with the least room. `nil` when no route leaves the entry.
    public func widestRoute(from entry: Opening, to accessPoint: AccessPoint) -> WidestRoute? {
        guard let widths = widths(from: entry), let start = seed(of: entry)?.cell else { return nil }
        let field = self.field
        let zone = grownZone(of: accessPoint)
        let reach = reach(from: entry, to: accessPoint)
        let walkway = constants.minimumPassageWidth
        if let step = reach.stepWidth,
            let target = field.snap(
                accessPoint.position, within: constants.sidleWidth / 2, allowed: zone.members.contains),
            let cells = field.routeCells(
                from: [start], to: target,
                passable: { cell in
                    zone.members.contains(cell)
                        ? field.width(ofCell: cell) >= step - 1e-9 : 2 * widths[cell] >= walkway - 1e-9
                })
        {
            let inside = cells.filter { zone.members.contains($0) }
            return widestRoute(cells, width: step, narrowestAmong: inside.isEmpty ? cells : inside) { cell in
                zone.members.contains(cell) ? step : walkway
            }
        }
        let width = reach.walkwayWidth
        guard width > 0,
            let target = zone.cells.max(by: {
                let first = zone.credited($0, routeHalfWidth: widths[$0])
                let second = zone.credited($1, routeHalfWidth: widths[$1])
                return first < second - 1e-9 || (abs(first - second) <= 1e-9 && $0 > $1)
            }),
            let cells = field.routeCells(from: [start], to: target, passable: { 2 * widths[$0] >= width - 1e-9 })
        else { return nil }
        return widestRoute(cells, width: width, narrowestAmong: cells) { _ in width }
    }

    /// The widest way between two entries, for drawing a failure; `nil` when none joins them.
    public func widestRoute(from entry: Opening, to other: Opening) -> WidestRoute? {
        guard let widths = widths(from: entry), let start = seed(of: entry)?.cell, let end = seed(of: other)?.cell,
            let width = widestPath(from: entry, to: other),
            let cells = field.routeCells(from: [start], to: end, passable: { 2 * widths[$0] >= width - 1e-9 })
        else { return nil }
        return widestRoute(cells, width: width, narrowestAmong: cells) { _ in width }
    }

    private func widestRoute(
        _ cells: [Int], width: Double, narrowestAmong candidates: [Int], minimumWidth: (Int) -> Double
    ) -> WidestRoute? {
        let field = self.field
        guard
            let narrowest = candidates.min(by: {
                field.width(ofCell: $0) < field.width(ofCell: $1) - 1e-9
                    || (abs(field.width(ofCell: $0) - field.width(ofCell: $1)) <= 1e-9 && $0 < $1)
            }), let position = cells.firstIndex(of: narrowest)
        else { return nil }
        let before = field.center(of: cells[max(position - 1, 0)])
        let after = field.center(of: cells[min(position + 1, cells.count - 1)])
        let direction = after.distance(to: before) > 1e-9 ? (after - before).normalized : Vec2(x: 1, z: 0)
        return WidestRoute(
            points: field.straightened(cells) { minimumWidth($0) - 1e-9 }, narrowest: field.center(of: narrowest),
            direction: direction, width: width)
    }

    /// The part of `shape` inside the room.
    public func clippedToRoom(_ shape: ConvexShape) -> Polygon {
        outline.clipped(to: shape)
    }

    // MARK: - Path internals

    /// Where a route from `entry` starts: the cell holding `Opening.interiorPoint(in:)`, 0.30 m inside the room from
    /// the opening's center, charged the exact clearance at that point. The doorway's width does not cap it.
    private func seed(of entry: Opening) -> (cell: Int, value: Double)? {
        guard let start = entry.interiorPoint(in: room), let cell = field.index(of: start) else { return nil }
        return (cell, field.exactClearance(at: start))
    }

    /// For every cell, half the width of the widest route to it from `entry`; cached per entry.
    private func widths(from entry: Opening) -> [Double]? {
        paths.widths(for: entry.id) {
            seed(of: entry).map { field.bottleneck(from: [($0.cell, $0.value)]) }
        }
    }

    /// An access point's grown use zone (see `grownZone(for:)`); cached.
    private func grownZone(of accessPoint: AccessPoint) -> GrownZone {
        paths.zone(for: "\(accessPoint.itemID)/\(accessPoint.side.rawValue)") { grownZone(for: accessPoint) }
    }

    /// The cells of `accessPoint`'s grown use zone; see `grownZone(for:)`.
    func grownZoneCells(of accessPoint: AccessPoint) -> [Int] {
        grownZone(of: accessPoint).cells
    }

    /// The cells any part of whose square lies within half a walkway of the access point's use zone clipped to the
    /// room, each with the best clearance a person can have in the part of the cell within that reach.
    ///
    /// A cell wholly within reach keeps its refined clearance. A cell only partly within reach is credited with the
    /// best exact clearance among points of its square within reach: samples every quarter cell, the projections of
    /// the samples beyond reach onto the reach boundary (where the best point often lies), or the point of the square
    /// nearest the zone when none of those is in the square. This keeps the arrival test and the reported
    /// walkway width from depending on where the item sits against the grid. A clipped zone that the room cuts into
    /// pieces comes back joined by zero-width seams; those are not part of the zone and are ignored.
    private func grownZone(for accessPoint: AccessPoint) -> GrownZone {
        let reach = constants.minimumPassageWidth / 2
        let zone = outline.clipped(to: accessPoint.useZone.shape)
        guard zone.vertices.count >= 3, zone.area > 1e-9 else {
            return GrownZone(cells: [], members: [], partial: [], credit: CreditCache { _ in 0 })
        }
        let allEdges = zone.edges
        // `zone.contains(_:)`, without building the edge list on every call: on the boundary (within 1e-9, seams
        // included) or inside by parity.
        @Sendable func inZone(_ point: Vec2) -> Bool {
            var inside = false
            for edge in allEdges {
                if edge.distance(to: point) <= 1e-9 { return true }
                if (edge.a.z > point.z) != (edge.b.z > point.z) {
                    let crossing = edge.a.x + (point.z - edge.a.z) / (edge.b.z - edge.a.z) * (edge.b.x - edge.a.x)
                    if point.x < crossing { inside.toggle() }
                }
            }
            return inside
        }
        // An edge with the zone on neither side is a seam.
        let edges = allEdges.filter { edge in
            guard edge.length > 1e-9 else { return false }
            let normal = Vec2(x: -edge.direction.z, z: edge.direction.x) * 1e-4
            return inZone(edge.midpoint + normal) != inZone(edge.midpoint - normal)
        }
        @Sendable func distanceToZone(_ point: Vec2) -> Double {
            if inZone(point) { return 0 }
            var nearest = Double.infinity
            for edge in edges { nearest = min(nearest, edge.distance(to: point)) }
            return nearest
        }
        /// The point where the line from `point` to the nearest point of the zone crosses the reach boundary.
        @Sendable func ontoReach(_ point: Vec2) -> Vec2? {
            guard
                let nearest = edges.map({ $0.closestPoint(to: point) }).min(by: {
                    $0.distance(to: point) < $1.distance(to: point)
                })
            else { return nil }
            let distance = nearest.distance(to: point)
            guard distance > reach else { return nil }
            return nearest + (point - nearest) * (reach / distance)
        }
        let field = self.field
        let half = field.cellSize / 2
        let bounds = BoundingBox(enclosing: zone.vertices)
        let margin = reach + half
        let grown = BoundingBox(
            min: bounds.min - Vec2(x: margin, z: margin), max: bounds.max + Vec2(x: margin, z: margin))
        var partial: Set<Int> = []
        let cells = field.cells(in: grown) { center in
            let corners = [
                center + Vec2(x: -half, z: -half), center + Vec2(x: -half, z: half), center + Vec2(x: half, z: half),
                center + Vec2(x: half, z: -half),
            ]
            // Most cells are settled by their center: wholly within reach, or wholly beyond it.
            let fromCenter = distanceToZone(center)
            if fromCenter > reach + half * 2.squareRoot() + 1e-9 { return false }
            if fromCenter + half * 2.squareRoot() <= reach + 1e-9 { return true }
            if corners.allSatisfy({ distanceToZone($0) <= reach + 1e-9 }) { return true }
            let square = ConvexShape(vertices: corners)
            let sides = square.edges
            let touches =
                corners.contains { inZone($0) } || zone.vertices.contains { square.contains($0) }
                || edges.contains { edge in sides.contains { $0.distance(to: edge) <= reach + 1e-9 } }
            guard touches, let index = field.index(of: center) else { return false }
            partial.insert(index)
            return true
        }
        // The credit of a partly reached cell, computed only when a search needs it.
        let credit: @Sendable (Int) -> Double = { index in
            let center = field.center(of: index)
            let corners = [
                center + Vec2(x: -half, z: -half), center + Vec2(x: -half, z: half), center + Vec2(x: half, z: half),
                center + Vec2(x: half, z: -half),
            ]
            let sides = polygonEdges(corners)
            // A credit is only ever used as `min(x, credit)`, where x is at most the cell's refined clearance, or,
            // for an entry's own cell, the exact clearance at a point of it; past that bound more samples change
            // nothing.
            let enough = max(field.width(ofCell: index) / 2, field.clearance(at: center) + half * 2.squareRoot() + 1e-9)
            // Clearance changes by at most the distance moved, so a point can beat `best` only if the center's
            // clearance plus its distance from the center does; others are skipped without changing the maximum.
            let atCenter = field.clearance(at: center)
            var best = -1.0
            func consider(_ point: Vec2) {
                guard atCenter + point.distance(to: center) + 1e-12 > best else { return }
                best = max(best, field.exactClearance(at: point))
            }
            for u in stride(from: -half, through: half + 1e-9, by: half / 2) {
                for v in stride(from: -half, through: half + 1e-9, by: half / 2) {
                    let sample = center + Vec2(x: u, z: v)
                    if distanceToZone(sample) <= reach + 1e-9 {
                        consider(sample)
                    } else if let onReach = ontoReach(sample), abs(onReach.x - center.x) <= half + 1e-9,
                        abs(onReach.z - center.z) <= half + 1e-9
                    {
                        // Clearance often grows away from the zone, so the best point is on the reach boundary.
                        consider(onReach)
                    }
                    if best >= enough { return best }
                }
            }
            if best < 0 {
                // Only a sliver of the square is within reach: judge it at the square's point nearest the zone,
                // which is a corner of the square or the projection of a zone vertex onto a side of it.
                let candidates = corners + zone.vertices.flatMap { vertex in sides.map { $0.closestPoint(to: vertex) } }
                let point = candidates.min { distanceToZone($0) < distanceToZone($1) } ?? center
                best = field.exactClearance(at: point)
            }
            return best
        }
        return GrownZone(cells: cells, members: Set(cells), partial: partial, credit: CreditCache(credit))
    }

    /// The measured width of the widest route inside `zone` from the arrival cells to the access point.
    private func stepWidth(
        from arrivals: [(cell: Int, value: Double)], to accessPoint: AccessPoint, in zone: GrownZone,
        field: ClearanceField
    )
        -> Double
    {
        guard
            let target = field.snap(
                accessPoint.position, within: constants.sidleWidth / 2, allowed: zone.members.contains)
        else { return 0 }
        // A partly reached cell is charged only the clearance its part within reach offers, so the last step cannot
        // run outside the grown zone through the rest of the cell.
        let best = field.bottleneck(
            from: arrivals.map { ($0.cell, min(field.width(ofCell: $0.cell) / 2, $0.value)) },
            to: target, within: zone.cells,
            cellLimit: { zone.partial.contains($0) ? zone.credit.value($0) : .infinity })
        return 2 * best
    }
}

private struct GrownZone: Sendable {
    var cells: [Int]
    var members: Set<Int>
    /// The cells only partly within reach.
    var partial: Set<Int>
    /// For a partly reached cell, the best clearance in the part within reach; computed on first use.
    var credit: CreditCache

    /// Half the width a route arriving at `cell` with `routeHalfWidth` is credited with.
    func credited(_ cell: Int, routeHalfWidth: Double) -> Double {
        partial.contains(cell) ? min(routeHalfWidth, credit.value(cell)) : routeHalfWidth
    }

    /// The widest credited arrival among `cells`, visiting them from the widest route down and computing a partial
    /// cell's credit only while it could still raise the answer.
    func widest(_ halfWidths: [Double]) -> Double {
        var best = 0.0
        for cell in cells.sorted(by: { halfWidths[$0] > halfWidths[$1] }) {
            guard halfWidths[cell] > best else { break }
            best = max(best, credited(cell, routeHalfWidth: halfWidths[cell]))
        }
        return best
    }

    /// The cells a route of at least `halfWidth` arrives at, with their credited half widths.
    func arrivals(_ halfWidths: [Double], atLeast halfWidth: Double) -> [(cell: Int, value: Double)] {
        cells.compactMap { cell in
            guard halfWidths[cell] >= halfWidth - 1e-9 else { return nil }
            let value = credited(cell, routeHalfWidth: halfWidths[cell])
            return value >= halfWidth - 1e-9 ? (cell, value) : nil
        }
    }
}

/// Partial cells' credits, computed once each. Rules may run on any thread, so access is locked.
private final class CreditCache: @unchecked Sendable {
    private let lock = NSLock()
    private let compute: @Sendable (Int) -> Double
    private var values: [Int: Double] = [:]

    init(_ compute: @escaping @Sendable (Int) -> Double) {
        self.compute = compute
    }

    func value(_ cell: Int) -> Double {
        if let cached = lock.withLock({ values[cell] }) { return cached }
        let value = compute(cell)
        lock.withLock { values[cell] = value }
        return value
    }
}

/// The clearance field and each entry's bottleneck search, computed once per context on first use. Rules may run on
/// any thread, so access is locked.
private final class PathCache: @unchecked Sendable {
    private let lock = NSLock()
    private let build: @Sendable () -> ClearanceField
    private var builtField: ClearanceField?
    private var widthsByEntry: [String: [Double]?] = [:]
    private var zones: [String: GrownZone] = [:]
    private var reaches: [String: RuleContext.Reach] = [:]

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

    func reach(for key: String, compute: () -> RuleContext.Reach) -> RuleContext.Reach {
        if let cached = lock.withLock({ reaches[key] }) { return cached }
        let value = compute()
        lock.withLock { reaches[key] = value }
        return value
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

/// The outline of something that stops a sweep: the room's walls, a blocking feature, or a floor item.
///
/// `edges[i]` runs from corner `i` to corner `i + 1`, and `into[i]` is its unit normal pointing into the barrier: out
/// of the room for the walls, into the footprint for a feature or an item.
private struct Barrier: Sendable {
    var ownerID: String?
    var isWall: Bool
    var edges: [Segment]
    var into: [Vec2]
    var corners: [Corner]

    /// A corner of the barrier and the two edges that meet there, which bound the barrier near it.
    struct Corner: Sendable {
        var point: Vec2
        /// Unit vectors from the corner along the edge arriving at it and along the edge leaving it.
        var towardBefore: Vec2
        var towardAfter: Vec2
        /// The inward normals of those two edges.
        var intoBefore: Vec2
        var intoAfter: Vec2
        /// Whether the barrier is convex at the corner (it fills less than a half turn around it).
        var isConvex: Bool

        /// How far the barrier reaches toward the unit `normal` from the corner: 1 when some direction into the
        /// barrier from the corner is `normal` itself, else the larger component along `normal` of its two edges. A
        /// value no more than the sine of the grazing angle means the barrier lies beside or behind a line through the
        /// corner square to `normal`.
        func reach(toward normal: Vec2) -> Double {
            let before = normal.dot(intoBefore) >= 0
            let after = normal.dot(intoAfter) >= 0
            if isConvex ? before && after : before || after { return 1 }
            return max(towardBefore.dot(normal), towardAfter.dot(normal))
        }
    }

    init(ownerID: String?, isWall: Bool, outline vertices: [Vec2]) {
        self.ownerID = ownerID
        self.isWall = isWall
        let edges = polygonEdges(vertices)
        self.edges = edges
        // Counterclockwise from above (a negative shoelace sum), the inside of an outline is on each edge's right.
        let side: Double = (shoelaceSum(vertices) < 0 ? 1 : -1) * (isWall ? -1 : 1)
        let into = edges.map { edge in
            let along = edge.direction
            return Vec2(x: along.z, z: -along.x) * side
        }
        self.into = into
        let count = vertices.count
        self.corners = vertices.indices.map { index in
            let before = (index + count - 1) % count
            let towardBefore = (edges[before].a - vertices[index]).normalized
            let towardAfter = (edges[index].b - vertices[index]).normalized
            return Corner(
                point: vertices[index], towardBefore: towardBefore, towardAfter: towardAfter,
                intoBefore: into[before], intoAfter: into[index], isConvex: towardAfter.dot(into[before]) > 0)
        }
    }
}

/// When a barrier near a moving edge stops it at once: within `tolerance` of the barrier, and moving into it at an
/// angle whose sine is more than `minimumApproach`.
private struct Contact: Sendable {
    var tolerance: Double
    var minimumApproach: Double

    init(_ constants: RuleConstants) {
        tolerance = constants.containmentTolerance
        minimumApproach = sin(constants.contactGrazingAngle * .pi / 180)
    }
}

/// How far `edge` moves along the unit `direction`, which points away from the item the edge belongs to, before it
/// runs into any barrier; `.infinity` when nothing is in the way.
///
/// The edge first meets a barrier where one of its ends meets a barrier edge, or where a barrier corner meets the
/// edge. Either way, a barrier stops it only where it moves into the barrier:
///
/// - An end of the edge runs into a barrier edge only when it moves toward the barrier's side of that edge. When the
///   end lies within `tolerance` of the edge's line, on either side, it moves into the barrier only at more than the
///   grazing angle; less, and the barrier runs beside it and is passed over. An end past the line, over the edge, by
///   at most `tolerance` is already touching it (distance 0), and one farther past is beyond it.
/// - A barrier corner is run into only when the barrier reaches from it past the moving edge's line at more than the
///   grazing angle (`Barrier.Corner.reach(toward:)`). A corner within `tolerance` of the edge's line counts only when
///   the edge moves at more than the grazing angle to itself, and one behind the line by at most `tolerance`, over the
///   edge, is already touching it.
private func sweep(_ edge: Segment, _ direction: Vec2, _ barriers: [Barrier], contact: Contact) -> Double {
    let span = edge.b - edge.a
    var ahead = Vec2(x: -span.z, z: span.x).normalized
    if ahead.dot(direction) < 0 { ahead = -ahead }
    var best = Double.infinity
    for barrier in barriers {
        for (index, other) in barrier.edges.enumerated() {
            for point in [edge.a, edge.b] {
                if let t = distance(
                    from: point, along: direction, to: other, into: barrier.into[index], contact: contact)
                {
                    best = min(best, t)
                }
            }
        }
        for corner in barrier.corners {
            if let t = distance(from: edge, ahead: ahead, along: direction, to: corner, contact: contact) {
                best = min(best, t)
            }
        }
    }
    return best
}

/// How far `point` moves along the unit `direction` before it runs into the barrier edge `segment`, whose unit normal
/// `into` points into the barrier; `nil` when it never does. See `sweep` for when contact counts.
private func distance(from point: Vec2, along direction: Vec2, to segment: Segment, into: Vec2, contact: Contact)
    -> Double?
{
    let approach = direction.dot(into)
    guard approach > 0 else { return nil }
    // How far the point lies past the edge's line, into the barrier; negative short of it.
    let height = (point - segment.a).dot(into)
    guard height <= contact.tolerance + 1e-9 else { return nil }
    let span = segment.b - segment.a
    if height >= -contact.tolerance - 1e-9 {
        guard approach > contact.minimumApproach else { return nil }
        if height >= -1e-9 {
            let along = (point - segment.a).dot(span) / span.dot(span)
            return along >= -1e-9 && along <= 1 + 1e-9 ? 0 : nil
        }
    }
    let denominator = direction.cross(span)
    guard abs(denominator) > 1e-12 else { return nil }
    let offset = segment.a - point
    let u = offset.cross(direction) / denominator
    guard u >= -1e-9, u <= 1 + 1e-9 else { return nil }
    return max(offset.cross(span) / denominator, 0)
}

/// How far `edge` moves along the unit `direction` before `corner` meets it; `nil` when it never does. `ahead` is the
/// edge's unit normal on the side it moves to. See `sweep` for when contact counts.
private func distance(
    from edge: Segment, ahead: Vec2, along direction: Vec2, to corner: Barrier.Corner, contact: Contact
) -> Double? {
    let approach = direction.dot(ahead)
    guard approach > 0, corner.reach(toward: ahead) > contact.minimumApproach else { return nil }
    // How far the corner lies ahead of the edge's line; negative behind it, inside the moving item.
    let height = (corner.point - edge.a).dot(ahead)
    guard height >= -contact.tolerance - 1e-9 else { return nil }
    let span = edge.b - edge.a
    if height <= contact.tolerance + 1e-9 {
        guard approach > contact.minimumApproach else { return nil }
        if height <= 1e-9 {
            let along = (corner.point - edge.a).dot(span) / span.dot(span)
            return along >= -1e-9 && along <= 1 + 1e-9 ? 0 : nil
        }
    }
    let back = -direction
    let denominator = back.cross(span)
    guard abs(denominator) > 1e-12 else { return nil }
    let offset = edge.a - corner.point
    let u = offset.cross(back) / denominator
    guard u >= -1e-9, u <= 1 + 1e-9 else { return nil }
    return max(offset.cross(span) / denominator, 0)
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
