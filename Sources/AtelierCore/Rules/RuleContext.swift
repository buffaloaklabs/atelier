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
///   `accessZoneDepth` deep, clipped to the room and to the item's side of a partition across it. Its grown form is
///   every cell any part of whose square lies within half a walkway of it, credited with the best clearance in the part
///   within reach (see `grownZone(for:)`). The walkway arrives when it reaches such a cell with a measured width of at
///   least `minimumPassageWidth`. Arrival and the reported width do not depend on where the item sits against the grid:
///   a queen bed with 0.36 m beside a wall reads 0.617 m at every offset, and the 0.438 m boundary for a dresser behind
///   a 0.51 m gap reads 0.435–0.440 m.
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
    /// The room as prepared once for every layout evaluated in it.
    public let prepared: PreparedRoom
    public let outline: Polygon
    /// Every item's footprint by ID.
    public let footprints: [String: OrientedBox]
    /// The items that occupy the floor (floor-mounted and not rugs), in layout order.
    public let floorItems: [PlacedItem]
    /// The footprints of `floorItems` and of the fixed features that block the floor.
    let obstacles: [ConvexShape]
    /// The side of a clearance-field cell: `constants.gridCellSize` when it lies in 0.01…0.25 m, else 0.05 m.
    let cellSize: Double
    /// The doors and passages a person walks through, in room order; closet doors, windows and pass-throughs (an
    /// opening set above `walkableSillMaximum`; decision 631) are not entries.
    public let entries: [Opening]
    public let accessPoints: [AccessPoint]
    /// Whether findings carry messages and overlays (`EvaluationMode.buildsDetail`). Rules skip work done only for
    /// them, such as finding the route a failure draws, when it is false.
    let buildsDetail: Bool
    /// Whether the soft rules will run (`EvaluationMode.runsSoftRules`). When they will not, a route search from an
    /// entry settles only the widths a walkway can use (see `computeReach`).
    let runsSoftRules: Bool

    private let barriers: [Barrier]
    private let paths: PathCache

    /// The context for `layout` in a validated `room`; it prepares the room for this one layout.
    public init(room: Room, layout: Layout, constants: RuleConstants = .standard) {
        self.init(prepared: PreparedRoom(validated: room, constants: constants), layout: layout)
    }

    /// The context for a validated `layout` in the room `prepared` holds.
    public init(prepared: PreparedRoom, layout: Layout) {
        self.init(prepared: prepared, layout: layout, buildsDetail: true)
    }

    init(prepared: PreparedRoom, layout: Layout, buildsDetail: Bool, runsSoftRules: Bool = true) {
        let layout = layout.measurable
        let room = prepared.room
        let constants = prepared.constants
        self.room = room
        self.layout = layout
        self.constants = constants
        self.prepared = prepared
        self.buildsDetail = buildsDetail
        self.runsSoftRules = runsSoftRules
        let outline = prepared.outline
        self.outline = outline
        self.footprints = Dictionary(
            layout.items.map { ($0.id, $0.footprint) }, uniquingKeysWith: { first, _ in first })
        let floorItems = layout.items.filter(\.occupiesFloor)
        self.floorItems = floorItems
        let itemShapes = floorItems.map(\.footprint.shape)
        self.obstacles = itemShapes + prepared.blockingFeatures.map(\.footprint.shape)
        self.cellSize = prepared.cellSize
        self.entries = prepared.entries
        self.paths = PathCache { ClearanceField(layer: prepared.clearanceLayer, adding: itemShapes) }

        let barriers =
            [prepared.wallBarrier] + prepared.featureBarriers
            + floorItems.map { Barrier(ownerID: $0.id, isWall: false, outline: $0.footprint.shape.vertices) }
        self.barriers = barriers
        let inset = SweepInset(constants)
        self.accessPoints = AccessPoint.points(for: layout.items, constants: constants) { edge, direction, itemID in
            sweep(edge, direction, barriers.filter { $0.ownerID != itemID }, inset: inset)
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
        prepared.dominantWallDirection
    }

    /// How far `edge` can move along `direction` (a unit vector pointing away from the item the edge belongs to)
    /// before it runs into a wall, a floor-blocking feature or a floor-occupying item not in `ignoring`: the clear
    /// floor beyond the edge, swept across its whole length.
    ///
    /// A barrier stops the edge where it reaches into the strip the edge sweeps by its end inset or more at a side (a
    /// tenth of the edge, 1 to 10 cm), or by `containmentTolerance` or more ahead (see `sweep`). So an item that
    /// `containment` accepts because it pokes a few millimeters into a wall ahead is measured as if it stood flush, a
    /// wall running beside the edge does not stop it until it cuts the inset into the strip, and the reading moves
    /// without a step as the item moves or turns, except where a barrier's corner enters or leaves the strip.
    public func clearDistance(from edge: Segment, direction: Vec2, ignoring: Set<String>) -> Double {
        sweep(
            edge, direction, barriers.filter { $0.ownerID.map { !ignoring.contains($0) } ?? true },
            inset: SweepInset(constants))
    }

    /// How far `edge` can move along `direction` before it runs into a wall, or with `includingFeatures` a
    /// floor-blocking feature. Items are ignored. Contact is judged as in `clearDistance(from:direction:ignoring:)`.
    public func wallDistance(from edge: Segment, direction: Vec2, includingFeatures: Bool = false) -> Double {
        let features = Set(room.fixedFeatures.filter(\.blocksFloor).map(\.id))
        return sweep(
            edge, direction,
            barriers.filter { $0.isWall || (includingFeatures && features.contains($0.ownerID ?? "")) },
            inset: SweepInset(constants))
    }

    /// The seats of `zone` a person lounges in: seating other than desk and dining chairs, in layout order.
    func loungeSeats(in zone: Zone) -> [PlacedItem] {
        items(in: zone).filter { $0.kind.isLoungeSeat && $0.mount == .floor }
    }

    /// The zone's primary seat: its widest lounge seat, the first in layout order on a tie (usually the sofa).
    func primarySeat(in zone: Zone) -> PlacedItem? {
        loungeSeats(in: zone).reduce(nil) { best, seat in
            guard let best, best.size.width >= seat.size.width else { return seat }
            return best
        }
    }

    /// The sofa, loveseat or sectional whose front faces `table` across its width: the table's center lies in front
    /// of the seat's front edge and within its width. The nearest such seat, or `nil`.
    func sofa(facing table: PlacedItem) -> PlacedItem? {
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
    func mainItem(of zone: Zone) -> PlacedItem? {
        items(in: zone).filter(\.occupiesFloor).reduce(nil) { best, item in
            guard let best, best.footprint.shape.area + 1e-4 >= item.footprint.shape.area else { return item }
            return best
        }
    }

    /// Where a person walks to reach a zone: its main item's access points, or, when the main item has none (a dining
    /// table), the access points of the zone's other items (its chairs). Empty when the zone has neither.
    func accessPoints(reaching zone: Zone) -> [AccessPoint] {
        guard let main = mainItem(of: zone) else { return [] }
        let own = accessPoints.filter { $0.itemID == main.id }
        guard own.isEmpty else { return own }
        let members = Set(items(in: zone).map(\.id))
        return accessPoints.filter { members.contains($0.itemID) }
    }

    /// The wall straight behind an item: the first wall hit by a ray from the middle of its back edge, pointing away
    /// from its front. A wall the back edge has crossed by no more than `containmentTolerance` is the wall behind.
    func wall(behind item: PlacedItem) -> Wall? {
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

    /// The main entry: the room's `mainEntryID` when it names an entry, or else the first door, or the first passage
    /// when there is no door.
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
        let key = ReachKey(entryID: entry.id, point: ZoneKey(accessPoint), walkway: walkway)
        return paths.reach(for: key) { computeReach(from: entry, to: accessPoint, walkway: walkway) }
    }

    /// How `entry` reaches `accessPoint`.
    ///
    /// When the soft rules will not run, it first searches from the entry only down to half the walkway: every cell a
    /// walkway that wide can reach then holds its final width, so the arrival cells, the step to the access point and
    /// the widest arrival are exactly what a full search gives. Only when no walkway arrives does it search fully, since
    /// the widest route that falls short is then the finding's measurement. The soft rules need every cell's width
    /// (`primaryWalkway`, `deadZone`), so with them it searches fully at once.
    private func computeReach(from entry: Opening, to accessPoint: AccessPoint, walkway: Double) -> Reach {
        if !runsSoftRules, walkway.isFinite, let settled = widths(from: entry, settlingDownTo: walkway / 2 - 1e-9) {
            let zone = grownZone(of: accessPoint)
            let arrivals = zone.arrivals(settled, atLeast: walkway / 2)
            if !arrivals.isEmpty {
                let widest = 2 * zone.widest(settled)
                let step = stepWidth(from: arrivals, to: accessPoint, in: zone, field: field)
                return Reach(walkwayWidth: widest, stepWidth: step, isReached: step >= constants.sidleWidth - 1e-9)
            }
        }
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
    func reaches(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> Bool {
        reach(from: entry, to: accessPoint, walkway: width).isReached
    }

    /// Whether a walkway `width` wide joins two entries.
    func reaches(from entry: Opening, to other: Opening, width: Double) -> Bool {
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
    func bestAccess(to zone: Zone, from entry: Opening) -> (point: AccessPoint, width: Double)? {
        // The first of the widest, with widths within 1e-9 tied, so rounding noise cannot pick the point.
        accessPoints(reaching: zone).map { (point: $0, width: widestPath(from: entry, to: $0) ?? 0) }
            .max { $0.width < $1.width - 1e-9 }
    }

    /// The route a walkway `width` wide takes from `entry` to where it arrives at `accessPoint`'s grown use zone (the
    /// arrival cell nearest the access point), as the points where it turns; `nil` when it does not arrive.
    func walkway(from entry: Opening, to accessPoint: AccessPoint, width: Double) -> [Vec2]? {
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

    /// The main route between two entries, the one `primaryWalkway` draws: the route a walkway as wide as the widest
    /// path between them, and at most `minimumPassageWidth`, takes (`walkway(from:to:width:)`); `nil` when no route
    /// joins them. Computed once per pair of entries and context, so `primaryWalkway` and `routeAvoidsSeating` share it.
    func mainRoute(from entry: Opening, to other: Opening) -> [Vec2]? {
        paths.route(for: RouteKey(from: entry.id, to: other.id)) {
            widestPath(from: entry, to: other).flatMap {
                walkway(from: entry, to: other, width: min($0, constants.minimumPassageWidth))
            }
        }
    }

    /// How many main routes this context has searched for, for tests that check a route is found once.
    var mainRouteSearches: Int {
        paths.routeSearches
    }

    /// The route a walkway `width` wide takes from one entry to another, or `nil`.
    func walkway(from entry: Opening, to other: Opening, width: Double) -> [Vec2]? {
        guard let start = seed(of: entry)?.cell, let end = seed(of: other)?.cell else { return nil }
        return field.route(from: start, to: end, minimumWidth: width)
    }

    /// A route drawn on the plan to show why a way is too narrow: its turning points, where it is narrowest, which way
    /// it runs there, and its measured width.
    struct WidestRoute: Sendable, Equatable {
        var points: [Vec2]
        var narrowest: Vec2
        /// The unit direction of the route at `narrowest`.
        var direction: Vec2
        var width: Double
    }

    /// The widest way from `entry` toward `accessPoint`, for drawing a failure. When the walkway does not arrive, it is
    /// the widest walkway into the grown use zone, and its width the walkway's; when the walkway arrives but the last
    /// step is too narrow, it runs on through the grown zone to the access point, and its width is the step's. The
    /// narrowest point is the route's cell with the least room. `nil` when no route leaves the entry.
    func widestRoute(from entry: Opening, to accessPoint: AccessPoint) -> WidestRoute? {
        guard let widths = widths(from: entry), let start = seed(of: entry)?.cell else { return nil }
        let field = self.field
        let zone = grownZone(of: accessPoint)
        let reach = reach(from: entry, to: accessPoint)
        let walkway = constants.minimumPassageWidth
        if let step = reach.stepWidth,
            let target = field.snap(
                accessPoint.position, within: constants.sidleWidth / 2, allowed: { zone.members.contains($0) }),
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
    func widestRoute(from entry: Opening, to other: Opening) -> WidestRoute? {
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
    func clippedToRoom(_ shape: ConvexShape) -> Polygon {
        outline.clipped(to: shape)
    }

    // MARK: - Path internals

    /// Where a route from `entry` starts: the cell holding `Opening.interiorPoint(in:)`, 0.30 m inside the room from
    /// the opening's center, charged the exact clearance at that point. The doorway's width does not cap it.
    private func seed(of entry: Opening) -> (cell: Int, value: Double)? {
        guard let start = prepared.interiorPoints[entry.id], let cell = field.index(of: start) else { return nil }
        return (cell, field.exactClearance(at: start))
    }

    /// For every cell, half the width of the widest route to it from `entry`; cached per entry.
    private func widths(from entry: Opening) -> [Double]? {
        paths.widths(for: WidthsKey(entryID: entry.id, floor: -.infinity)) {
            seed(of: entry).map { field.bottleneck(from: [($0.cell, $0.value)]) }
        }
    }

    /// `widths(from:)` settled only down to `floor`: exact for every cell whose half width is at least `floor`, a
    /// lower bound below it (see `ClearanceField.bottleneck(from:settlingDownTo:)`); cached per entry and floor.
    private func widths(from entry: Opening, settlingDownTo floor: Double) -> [Double]? {
        paths.widths(for: WidthsKey(entryID: entry.id, floor: floor)) {
            seed(of: entry).map { field.bottleneck(from: [($0.cell, $0.value)], settlingDownTo: floor) }
        }
    }

    /// An access point's grown use zone (see `grownZone(for:)`); cached.
    private func grownZone(of accessPoint: AccessPoint) -> GrownZone {
        paths.zone(for: ZoneKey(accessPoint)) { grownZone(for: accessPoint) }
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
    /// pieces comes back joined by zero-width seams; those are not part of the zone and are ignored. The pieces beyond
    /// a partition are left out. The reach still passes a thin partition, but a cell there lies nearer the partition
    /// than half a walkway, so no walkway arrives at it.
    private func grownZone(for accessPoint: AccessPoint) -> GrownZone {
        let reach = constants.minimumPassageWidth / 2
        let shape = accessPoint.useZone.shape
        // Floor beyond a partition is not where a person stands to use the item (decision 1771).
        let zone =
            accessPoint.accessedEdge.map { outline.clipped(to: shape, reachedFrom: $0) } ?? outline.clipped(to: shape)
        guard zone.vertices.count >= 3, zone.area > 1e-9 else {
            return GrownZone(cells: [], columns: 1, partial: [], credit: CreditCache { _ in 0 })
        }
        let allEdges = zone.edges
        let zoneBounds = BoundingBox(enclosing: zone.vertices)
        // `zone.contains(_:)`, without building the edge list on every call: on the boundary (within 1e-9, seams
        // included) or inside by parity. A point more than 1e-8 outside the zone's bounding box is more than 1e-9 from
        // every edge, and its parity is even (a ray from it crosses every edge it straddles, or none), so it is outside
        // without looking at the edges.
        @Sendable func inZone(_ point: Vec2) -> Bool {
            if point.x < zoneBounds.min.x - 1e-8 || point.x > zoneBounds.max.x + 1e-8
                || point.z < zoneBounds.min.z - 1e-8
                || point.z > zoneBounds.max.z + 1e-8
            {
                return false
            }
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
            // The first of the nearest closest points, as `min(by:)` over the edges in order would pick it.
            var found: Vec2?
            var foundDistance = Double.infinity
            for edge in edges {
                let candidate = edge.closestPoint(to: point)
                let distance = candidate.distance(to: point)
                if found == nil || distance < foundDistance {
                    found = candidate
                    foundDistance = distance
                }
            }
            guard let nearest = found else { return nil }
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
            // Most cells are settled by their center: wholly within reach, or wholly beyond it.
            let fromCenter = distanceToZone(center)
            if fromCenter > reach + half * 2.squareRoot() + 1e-9 { return false }
            if fromCenter + half * 2.squareRoot() <= reach + 1e-9 { return true }
            let corners = [
                center + Vec2(x: -half, z: -half), center + Vec2(x: -half, z: half), center + Vec2(x: half, z: half),
                center + Vec2(x: half, z: -half),
            ]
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
                let sides = polygonEdges(corners)
                let candidates = corners + zone.vertices.flatMap { vertex in sides.map { $0.closestPoint(to: vertex) } }
                let point = candidates.min { distanceToZone($0) < distanceToZone($1) } ?? center
                best = field.exactClearance(at: point)
            }
            return best
        }
        return GrownZone(cells: cells, columns: field.columns, partial: partial, credit: CreditCache(credit))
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
                accessPoint.position, within: constants.sidleWidth / 2, allowed: { zone.members.contains($0) })
        else { return 0 }
        // A partly reached cell is charged only the clearance its part within reach offers, so the last step cannot
        // run outside the grown zone through the rest of the cell.
        let best = field.bottleneck(
            from: arrivals.map { ($0.cell, min(field.width(ofCell: $0.cell) / 2, $0.value)) },
            to: target, within: zone.cells,
            cellLimit: { zone.isPartial($0) ? zone.credit.value($0) : .infinity })
        return 2 * best
    }
}

private struct GrownZone: Sendable {
    var cells: [Int]
    var members: CellMask
    /// The cells only partly within reach.
    var partial: CellMask
    /// For a partly reached cell, the best clearance in the part within reach; computed on first use.
    var credit: CreditCache

    /// A zone of `cells` in a field `columns` wide, `partial` of them only partly within reach.
    init(cells: [Int], columns: Int, partial: Set<Int>, credit: CreditCache) {
        self.cells = cells
        self.members = CellMask(cells, columns: columns)
        self.partial = CellMask(Array(partial), columns: columns)
        self.credit = credit
    }

    func isPartial(_ cell: Int) -> Bool {
        partial.contains(cell)
    }

    /// Half the width a route arriving at `cell` with `routeHalfWidth` is credited with.
    func credited(_ cell: Int, routeHalfWidth: Double) -> Double {
        isPartial(cell) ? min(routeHalfWidth, credit.value(cell)) : routeHalfWidth
    }

    /// The widest credited arrival among `cells`: the widest route into a cell wholly within reach, then the partly
    /// reached cells from the widest route down, computing a credit only while it could still raise the answer (a
    /// cell's credited width is never more than its route's).
    func widest(_ halfWidths: [Double]) -> Double {
        var best = 0.0
        var partlyReached: [Int] = []
        for cell in cells {
            if isPartial(cell) { partlyReached.append(cell) } else { best = max(best, halfWidths[cell]) }
        }
        for cell in partlyReached.sorted(by: { halfWidths[$0] > halfWidths[$1] }) {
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

/// A set of cells of a field `columns` wide, as flags over the rectangle of rows and columns they span.
private struct CellMask: Sendable {
    private let columns: Int
    private let lowColumn: Int
    private let lowRow: Int
    private let width: Int
    private let height: Int
    private let flags: [Bool]

    init(_ cells: [Int], columns: Int) {
        self.columns = columns
        guard let first = cells.first else {
            (lowColumn, lowRow, width, height, flags) = (0, 0, 0, 0, [])
            return
        }
        var low = (column: first % columns, row: first / columns)
        var high = low
        for cell in cells {
            low = (min(low.column, cell % columns), min(low.row, cell / columns))
            high = (max(high.column, cell % columns), max(high.row, cell / columns))
        }
        lowColumn = low.column
        lowRow = low.row
        width = high.column - low.column + 1
        height = high.row - low.row + 1
        var flags = Array(repeating: false, count: width * height)
        for cell in cells { flags[(cell / columns - low.row) * width + cell % columns - low.column] = true }
        self.flags = flags
    }

    func contains(_ cell: Int) -> Bool {
        let column = cell % columns - lowColumn
        let row = cell / columns - lowRow
        return column >= 0 && column < width && row >= 0 && row < height && flags[row * width + column]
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

/// An access point's grown zone, by its item and side.
private struct ZoneKey: Hashable, Sendable {
    var itemID: String
    var side: AccessPoint.Side

    init(_ point: AccessPoint) {
        itemID = point.itemID
        side = point.side
    }
}

/// An entry's route search, full (`floor` −∞) or settled down to `floor`.
private struct WidthsKey: Hashable, Sendable {
    var entryID: String
    var floor: Double
}

/// The main route between two entries.
private struct RouteKey: Hashable, Sendable {
    var from: String
    var to: String
}

/// How an entry reaches an access point with a walkway of a given width.
private struct ReachKey: Hashable, Sendable {
    var entryID: String
    var point: ZoneKey
    var walkway: Double
}

/// The clearance field and each entry's bottleneck search, computed once per context on first use. Rules may run on
/// any thread, so access is locked.
private final class PathCache: @unchecked Sendable {
    private let lock = NSLock()
    private let build: @Sendable () -> ClearanceField
    private var builtField: ClearanceField?
    private var widthsByEntry: [WidthsKey: [Double]?] = [:]
    private var zones: [ZoneKey: GrownZone] = [:]
    private var reaches: [ReachKey: RuleContext.Reach] = [:]
    private var routes: [RouteKey: [Vec2]?] = [:]
    private var searchedRoutes = 0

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

    func reach(for key: ReachKey, compute: () -> RuleContext.Reach) -> RuleContext.Reach {
        if let cached = lock.withLock({ reaches[key] }) { return cached }
        let value = compute()
        lock.withLock { reaches[key] = value }
        return value
    }

    func zone(for key: ZoneKey, compute: () -> GrownZone) -> GrownZone {
        if let cached = lock.withLock({ zones[key] }) { return cached }
        let value = compute()
        lock.withLock { zones[key] = value }
        return value
    }

    func route(for key: RouteKey, compute: () -> [Vec2]?) -> [Vec2]? {
        if let cached = lock.withLock({ routes[key] }) { return cached }
        let value = compute()
        lock.withLock {
            routes[key] = value
            searchedRoutes += 1
        }
        return value
    }

    var routeSearches: Int {
        lock.withLock { searchedRoutes }
    }

    func widths(for key: WidthsKey, compute: () -> [Double]?) -> [Double]? {
        if let cached = lock.withLock({ widthsByEntry[key] }) { return cached }
        let value = compute()
        lock.withLock { widthsByEntry[key] = value }
        return value
    }
}

/// The outline of something that stops a sweep: the room's walls, a blocking feature, or a floor item.
///
/// `edges[i]` runs from corner `i` to corner `i + 1`, and `into[i]` is its unit normal pointing into the barrier: out
/// of the room for the walls, into the footprint for a feature or an item.
struct Barrier: Sendable {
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
        /// value of 0 or less means the barrier lies behind a line through the corner square to `normal`, or along it.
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

/// When a barrier near a moving point stops it at once: within `tolerance` of the barrier, and moving into it at an
/// angle whose sine is more than `minimumApproach`. `wall(behind:)` casts its ray with `init(_:)`; a sweep uses
/// `exact`, since it moves an inset edge that starts clear of every barrier (see `sweep`).
private struct Contact: Sendable {
    var tolerance: Double
    var minimumApproach: Double

    init(_ constants: RuleConstants) {
        tolerance = constants.containmentTolerance
        minimumApproach = sin(constants.contactGrazingAngle * .pi / 180)
    }

    private init(tolerance: Double, minimumApproach: Double) {
        self.tolerance = tolerance
        self.minimumApproach = minimumApproach
    }

    /// First contact by geometry alone: a barrier stops a point or edge the moment it moves into it, at any angle.
    static let exact = Contact(tolerance: 0, minimumApproach: 0)
}

/// How much a sweep shortens each end of the moving edge, and how far behind its line it starts.
struct SweepInset: Sendable {
    /// The start offset behind the edge's line, and the smallest end inset: `containmentTolerance`.
    var tolerance: Double
    var share: Double
    var maximum: Double

    init(_ constants: RuleConstants) {
        tolerance = constants.containmentTolerance
        share = constants.sweepEndInsetShare
        maximum = constants.sweepEndInsetMaximum
    }

    /// The end inset of an edge `length` long: `share` of it, at least `tolerance`, at most `maximum` (and never
    /// under `tolerance`, whatever `maximum` is).
    func end(forLength length: Double) -> Double {
        max(tolerance, min(maximum, share * length))
    }
}

/// How far `edge` moves along the unit `direction`, which points away from the item the edge belongs to, before a
/// barrier reaches into the strip it sweeps; `.infinity` when nothing is in the way.
///
/// The edge is shortened at each end by its end inset (`SweepInset.end(forLength:)`: a tenth of its length, 1 to
/// 10 cm), or to its midpoint when it is no longer than twice that, and started `containmentTolerance` behind its own
/// line, back along `direction`. The reading is how far that inset edge moves before it first meets a barrier
/// (`firstContact`), less the `containmentTolerance` it started behind, and never less than 0 (rulings of 2026-09-28
/// and 2026-09-29 on the M0 re-review's F1 and the M2 review's finding 2). It follows that:
///
/// - An edge up to `containmentTolerance` into a barrier ahead, or touching it, reads 0, at any angle.
/// - A barrier beside the strip, including one the edge's end has crossed by less than the end inset (an item poking
///   into a side wall, a table's corner in a chair's), does not stop it. One converging on an end at an angle `a`
///   stops it where it reaches the end inset into the strip: `(gap + inset × cos a) / sin a` for a straight wall whose
///   line the end stands `gap` short of, which grows without a step as `a` falls to 0 and is capped by whatever lies
///   beyond.
/// - A barrier that reaches exactly the end inset into the strip's side, or exactly `containmentTolerance` past its
///   start, stops it: contact is judged with 1e-9 m on the side of touching, so the tie always reads short and does not
///   depend on the order anything is computed in.
/// - The reading moves with the edge's position and direction without a step, except where a barrier's corner enters
///   or leaves the strip (a wall ending beside the strip, an item's corner at its side), where the clear floor itself
///   steps.
/// - For a pose the hard rules accept, the inset edge starts clear of every barrier and inside the room, so the
///   reading is finite. For a pose they reject (an item more than 1 cm into a wall or another item) it may pass
///   through a barrier its inset edge starts inside, or read `.infinity`; such a pose's soft readings mean nothing.
private func sweep(_ edge: Segment, _ direction: Vec2, _ barriers: [Barrier], inset: SweepInset) -> Double {
    let along = edge.b - edge.a
    let length = along.length
    let back = direction * inset.tolerance
    let end = inset.end(forLength: length)
    let moving: Segment
    if length > 2 * end {
        let shortening = along * (end / length)
        moving = Segment(a: edge.a + shortening - back, b: edge.b - shortening - back)
    } else {
        moving = Segment(a: edge.midpoint - back, b: edge.midpoint - back)
    }
    return max(0, firstContact(moving, direction, barriers) - inset.tolerance)
}

/// How far `edge` moves along the unit `direction` before it first runs into a barrier, by geometry alone; `.infinity`
/// when nothing is in the way.
///
/// The edge first meets a barrier where one of its ends meets a barrier edge, or where a barrier corner meets the
/// edge. Either way, a barrier counts only where the edge moves into it: an end moving toward the barrier's side of a
/// barrier edge, from the free side of its line or on it; or a barrier corner ahead of the edge, or on its line, from
/// which the barrier reaches into the side the edge moves toward (`Barrier.Corner.reach(toward:)`). An end already past
/// a barrier edge's line, or a corner behind the moving edge, is left alone: the inset edge a sweep moves starts clear
/// of every barrier in a pose the hard rules accept.
private func firstContact(_ edge: Segment, _ direction: Vec2, _ barriers: [Barrier]) -> Double {
    let contact = Contact.exact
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
            if let t = distance(from: edge, ahead: ahead, along: direction, to: corner) {
                best = min(best, t)
            }
        }
    }
    return best
}

/// How far `point` moves along the unit `direction` before it runs into the barrier edge `segment`, whose unit normal
/// `into` points into the barrier; `nil` when it never does. A sweep passes `Contact.exact` (see `firstContact`).
///
/// It runs into the edge only when it moves toward the barrier's side. Within `contact.tolerance` of the edge's line,
/// on either side, it does so only at an angle whose sine is more than `contact.minimumApproach`, and a point past the
/// line by at most the tolerance, over the edge, is already touching it (distance 0); one farther past is beyond it.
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

/// How far `edge` moves along the unit `direction` before `corner` meets it, by geometry alone; `nil` when it never
/// does. `ahead` is the edge's unit normal on the side it moves to. The corner counts only when it lies ahead of the
/// edge's line, or on it, and the barrier reaches from it into the side the edge moves toward.
private func distance(from edge: Segment, ahead: Vec2, along direction: Vec2, to corner: Barrier.Corner) -> Double? {
    let approach = direction.dot(ahead)
    guard approach > 0, corner.reach(toward: ahead) > 0 else { return nil }
    // How far the corner lies ahead of the edge's line; negative behind it.
    let height = (corner.point - edge.a).dot(ahead)
    guard height >= -1e-9 else { return nil }
    let span = edge.b - edge.a
    if height <= 1e-9 {
        let along = (corner.point - edge.a).dot(span) / span.dot(span)
        return along >= -1e-9 && along <= 1 + 1e-9 ? 0 : nil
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
    let edges = shape.edges
    if shape.contains(segment.a, edges: edges) || shape.contains(segment.b, edges: edges) { return 0 }
    if edges.contains(where: { $0.intersects(segment) }) { return 0 }
    var nearest = Double.infinity
    for vertex in shape.vertices { nearest = min(nearest, segment.distance(to: vertex)) }
    for edge in edges { nearest = min(nearest, min(edge.distance(to: segment.a), edge.distance(to: segment.b))) }
    return nearest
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
