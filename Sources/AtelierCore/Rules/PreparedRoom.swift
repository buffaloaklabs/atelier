import Foundation

/// A validated room with everything the rules measure from the room alone worked out once, so many layouts can be
/// evaluated against it (`RuleCatalog.evaluate(prepared:layout:mode:)`, `RuleContext.init(prepared:layout:)`).
///
/// It holds the outline and the barriers sweeps run into (the walls and the fixed features that block the floor); the
/// entries, their doorways and where a route starts inside each; each opening's swing sectors and approach area; each
/// window's zone; each fireplace's clear area and the box it is measured from; the room's dominant wall direction; and
/// the clearance field's room layer, built on first use and shared by every layout's field. The door approach, window
/// zone and fireplace area come from the helpers the room description uses (`DoorApproachClearRule.approachArea`,
/// `WindowBlockingRule.zone`, `FireplaceClearRule.clearArea`), so the rules and the prompt cannot drift apart.
///
/// It is immutable apart from that one lazily built layer and the grid-point clearances the layer keeps, both behind a
/// lock, so it may be shared across concurrent evaluations. The results are the same as evaluating each layout with
/// `RuleCatalog.evaluate(room:layout:constants:)`, byte for byte.
public struct PreparedRoom: Sendable {
    /// The validated room.
    public private(set) var room: Room
    public let constants: RuleConstants

    let outline: Polygon
    /// The room's walls as one barrier, then each floor-blocking feature's.
    let wallBarrier: Barrier
    let featureBarriers: [Barrier]
    let blockingFeatures: [FixedFeature]
    /// The doors and passages a person walks through (`Opening.isWayIn`), in room order; a pass-through is none.
    let entries: [Opening]
    /// Where a route from each entry starts (`Opening.interiorPoint(in:)`), by opening ID.
    let interiorPoints: [String: Vec2]
    /// Each opening's swing sectors as shapes, by opening ID; empty for an opening that sweeps nothing.
    let swingSectors: [String: [ConvexShape]]
    /// The area in front of each door, passage and closet door a person walks through, clipped to the room, by opening
    /// ID; none for a window or a pass-through (decision 631).
    let approachAreas: [String: Polygon]
    /// The zone in front of each window, clipped to the room, by opening ID.
    let windowZones: [String: Polygon]
    /// Each fireplace's clear area and the box whose front it is measured from, by feature ID.
    let fireplaceAreas: [String: (area: Polygon, box: OrientedBox)]
    /// The length-weighted wall direction modulo 90° (see `RuleContext.dominantWallDirection`).
    let dominantWallDirection: Vec2?
    /// The yaws an item may take in the room (`RoomDirections`), which `alignment` accepts.
    let directions: RoomDirections
    /// The side of a clearance-field cell: `constants.gridCellSize` when it lies in 0.01…0.25 m, else 0.05 m.
    let cellSize: Double
    /// One per closet `Closet.asRoom(in:)` can build, prepared with the room, in the room's closet order; empty for a
    /// room without closets (decision 1315).
    public let closets: [PreparedCloset]
    private let layer: LazyBox<ClearanceLayer>
    private let routes: LazyBox<[[Vec2]]>
    private let ways = WayAroundCache()

    /// Validates `room` and prepares the validated copy.
    public init(_ room: Room, constants: RuleConstants = .standard) throws(ValidationError) {
        self.init(validated: try room.validated(), constants: constants)
    }

    /// This room with `roomType` in place of its own. Nothing prepared here reads the type, so everything else, the
    /// clearance field and routes included, is shared with this one.
    public func withRoomType(_ roomType: RoomType) -> PreparedRoom {
        var copy = self
        copy.room.roomType = roomType
        return copy
    }

    /// Prepares a room that has already been validated.
    init(validated room: Room, constants: RuleConstants) {
        self.room = room
        self.constants = constants
        let outline = room.outlinePolygon
        self.outline = outline
        let blockingFeatures = room.fixedFeatures.filter(\.blocksFloor)
        self.blockingFeatures = blockingFeatures
        self.wallBarrier = Barrier(ownerID: nil, isWall: true, outline: outline.vertices)
        self.featureBarriers = blockingFeatures.map {
            Barrier(ownerID: $0.id, isWall: false, outline: $0.footprint.shape.vertices)
        }
        // A passage into a closet leads only into the closet, so it is no entry (decision 1313).
        let entries = room.waysIn(maximumSill: constants.walkableSillMaximum)
        self.entries = entries
        // Validation rejects an opening on an unknown wall, so the helpers below never return nil for lack of one.
        var interiorPoints: [String: Vec2] = [:]
        for entry in entries { interiorPoints[entry.id] = entry.interiorPoint(in: room) }
        self.interiorPoints = interiorPoints
        var swingSectors: [String: [ConvexShape]] = [:]
        var approachAreas: [String: Polygon] = [:]
        var windowZones: [String: Polygon] = [:]
        for opening in room.openings {
            swingSectors[opening.id] = (opening.swingSectors(in: room) ?? []).map { $0.shape() }
            if opening.kind == .window {
                windowZones[opening.id] = WindowBlockingRule.zone(
                    of: opening, in: room, depth: constants.windowZoneDepth)
            } else if opening.isWalkable(maximumSill: constants.walkableSillMaximum) {
                approachAreas[opening.id] = DoorApproachClearRule.approachArea(
                    of: opening, in: room, depth: constants.doorApproachDepth)
            }
        }
        self.swingSectors = swingSectors
        self.approachAreas = approachAreas
        self.windowZones = windowZones
        var fireplaceAreas: [String: (area: Polygon, box: OrientedBox)] = [:]
        for fireplace in room.fixedFeatures where fireplace.kind == .fireplace {
            fireplaceAreas[fireplace.id] = (
                FireplaceClearRule.clearArea(of: fireplace, in: room, clearance: constants.fireplaceClearance),
                FireplaceClearRule.facing(fireplace.footprint, in: room)
            )
        }
        self.fireplaceAreas = fireplaceAreas
        self.directions = RoomDirections(room)
        self.dominantWallDirection = Self.dominantDirection(of: room.walls)
        let cellSize = (0.01...0.25).contains(constants.gridCellSize) ? constants.gridCellSize : 0.05
        self.cellSize = cellSize
        // A closet's room has no closets of its own, so this goes one level deep.
        self.closets = (room.closets ?? []).compactMap { closet in
            closet.asRoom(in: room).map { closetRoom in
                PreparedCloset(
                    closetID: closet.id, isWalkIn: closet.isWalkIn(in: room),
                    room: PreparedRoom(validated: closetRoom, constants: constants))
            }
        }
        let doorways = entries.compactMap { $0.segment(in: room) }
        let fixed = blockingFeatures.map(\.footprint.shape)
        let layer = LazyBox {
            ClearanceLayer(outline: outline, obstacles: fixed, openings: doorways, cellSize: cellSize)
        }
        self.layer = layer
        let minimumWidth = constants.minimumPassageWidth
        let starts = interiorPoints
        self.routes = LazyBox {
            Self.entryRoutes(layer: layer.value, entries: entries, interiorPoints: starts, minimumWidth: minimumWidth)
        }
    }

    /// The room's own routes between each pair of its entries, in room order (the pairs no route joins left out):
    /// in the room with its walls, doorways and floor-blocking features and no furniture, the route a walkway as wide
    /// as the widest path between the two, and at most `minimumPassageWidth`, takes, as `RuleContext.mainRoute` finds
    /// a layout's. The line people walk between two doors, which furniture has to make way for; `diningClearance` reads
    /// it (decision 273). It depends on the room alone, so it is found once, on first use, and never moves with the
    /// furniture. Empty for a room with fewer than two entries.
    var entryRoutes: [[Vec2]] {
        routes.value
    }

    private static func entryRoutes(
        layer: ClearanceLayer, entries: [Opening], interiorPoints: [String: Vec2], minimumWidth: Double
    ) -> [[Vec2]] {
        guard entries.count >= 2 else { return [] }
        let field = ClearanceField(layer: layer, adding: [])
        var routes: [[Vec2]] = []
        for (index, entry) in entries.enumerated() {
            guard let from = interiorPoints[entry.id], let start = field.index(of: from) else { continue }
            let widths = field.bottleneck(from: [(start, field.exactClearance(at: from))])
            for other in entries[(index + 1)...] {
                guard let to = interiorPoints[other.id], let end = field.index(of: to) else { continue }
                let widest = min(2 * widths[end], 2 * field.exactClearance(at: to))
                guard widest > 1e-9,
                    let route = field.route(from: start, to: end, minimumWidth: min(widest, minimumWidth)),
                    route.count >= 2
                else { continue }
                routes.append(route)
            }
        }
        return routes
    }

    /// The measured width of the widest route joining two entries in the room with its fixed features, no items, and
    /// `seat` and `corridor` added as obstacles; 0 when none joins them. `routeAvoidsSeating` reads it to tell how much
    /// of a crossing before a room-fixed focal point the room forces (fix round 2 of Task 6). It depends on nothing but
    /// the room, the seat's footprint, the corridor and the pair, so it is kept here, keyed by those, and serves every
    /// layout that leaves the seat where it is.
    func wayAround(from entry: Opening, to other: Opening, seat: OrientedBox, corridor: ConvexShape) -> Double {
        let key = WayAroundKey(
            from: entry.id, to: other.id,
            seat: [seat.center.x, seat.center.z, seat.width, seat.depth, seat.yawDegrees],
            corridor: corridor.vertices.flatMap { [$0.x, $0.z] })
        return ways.value(for: key) {
            let field = ClearanceField(layer: clearanceLayer, adding: [seat.shape, corridor])
            guard let from = interiorPoints[entry.id], let to = interiorPoints[other.id],
                let start = field.index(of: from), let end = field.index(of: to)
            else { return 0 }
            let widths = field.bottleneck(from: [(start, field.exactClearance(at: from))])
            return max(0, min(2 * widths[end], 2 * field.exactClearance(at: to)))
        }
    }

    /// How many way-around searches this preparation has made, for tests that check a search is made once.
    var wayAroundSearches: Int {
        ways.searches
    }

    /// Whether this preparation holds `room`: the room validates to exactly the room prepared. A room edited after it
    /// was prepared (a column added, a door moved) is not seen by the preparation, so a caller that keeps both checks
    /// here before evaluating, or keeps only the `PreparedRoom`.
    public func holds(_ room: Room) -> Bool {
        (try? room.validated()) == self.room
    }

    /// The clearance field's room layer: walls with the doorways left out, and the floor-blocking features.
    var clearanceLayer: ClearanceLayer {
        layer.value
    }

    /// The mean of the walls' directions weighted by their lengths, with each angle multiplied by four so that
    /// directions 90° apart agree; `nil` when the walls cancel out.
    private static func dominantDirection(of walls: [Wall]) -> Vec2? {
        var sum = Vec2(x: 0, z: 0)
        for wall in walls {
            let span = wall.end - wall.start
            let angle = 4 * atan2(span.z, span.x)
            sum = sum + Vec2(x: cos(angle), z: sin(angle)) * span.length
        }
        guard sum.length > 1e-9 else { return nil }
        let angle = atan2(sum.z, sum.x) / 4
        return Vec2(x: cos(angle), z: sin(angle))
    }
}

extension PreparedRoom {
    /// A closet of the room as a small room (`Closet.asRoom(in:)`), prepared once, which its items are evaluated
    /// against (decision 1315).
    public struct PreparedCloset: Sendable {
        public let closetID: String
        /// Whether the closet is a walk-in (`Closet.isWalkIn(in:)`), which chooses the rules its items answer to.
        public let isWalkIn: Bool
        /// The closet as a room, in the room's frame, its openings under their own IDs.
        public let room: PreparedRoom
    }
}

/// A value built once, on first use, from any thread.
private final class LazyBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private let build: @Sendable () -> Value
    private var built: Value?

    init(_ build: @escaping @Sendable () -> Value) {
        self.build = build
    }

    var value: Value {
        lock.withLock {
            if let built { return built }
            let layer = build()
            built = layer
            return layer
        }
    }
}

/// A way-around search's inputs.
private struct WayAroundKey: Hashable, Sendable {
    var from: String
    var to: String
    var seat: [Double]
    var corridor: [Double]
}

/// The way-around widths a prepared room has measured, shared by every evaluation in it. Rules may run on any thread,
/// so access is locked. A search over many candidates moves the seat often, so the cache is cleared when it holds 4,096
/// widths; each is a few hundred bytes.
private final class WayAroundCache: @unchecked Sendable {
    private let lock = NSLock()
    private var widths: [WayAroundKey: Double] = [:]
    private var made = 0

    func value(for key: WayAroundKey, compute: () -> Double) -> Double {
        if let cached = lock.withLock({ widths[key] }) { return cached }
        let value = compute()
        lock.withLock {
            if widths.count >= 4096 { widths.removeAll(keepingCapacity: true) }
            widths[key] = value
            made += 1
        }
        return value
    }

    var searches: Int {
        lock.withLock { made }
    }
}
