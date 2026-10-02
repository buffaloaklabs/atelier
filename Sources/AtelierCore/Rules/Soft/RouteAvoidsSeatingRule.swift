import Foundation

/// The main routes between a room's entries do not pass between a seat and what it faces: for each seat with a focal
/// point, the route runs at most 0.30 m through its viewing corridor, and ideally not at all.
///
/// The seats are the pairs `seatingFacesFocal` judges: the primary seat (the widest lounge seat) of each conversation,
/// media and reading zone with a focal point. A seat's viewing corridor is the convex area between its front edge and
/// the focal item's front edge, or, for a focal point that is not an item (a fireplace's front, an opening, a point on
/// a wall), the focal point itself. The routes are the ones `primaryWalkway` draws between each pair of entries
/// (`RuleContext.mainRoute(from:to:)`): the shortest route a walkway as wide as the widest path, and at most
/// `minimumPassageWidth`, takes, searched once per pair and shared with `primaryWalkway`. A seat's finding measures the
/// longest stretch any one route runs inside its corridor and names that route's entries; 0.30 m allows a route that
/// clips a corridor's corner.
///
/// What the room forces is not charged to the layout (fix round 2 of Task 6). For a focal point the room fixes (a fixed
/// feature or an opening) and a pair whose route crosses the corridor, the widest route joining the two entries is
/// measured in the room with its fixed features and no items, with only the seat's footprint, squared to the nearest of
/// the room's allowed directions about its center (fix round 3), and its corridor added (`PreparedRoom.wayAround`, W). The layout answers for the share `g = (W − sidleWidth) / (w − sidleWidth)`, clamped to
/// 0…1, where `w` is the width the main route is judged at, and the pair scores `1 − g × (1 − s)`, `s` being the
/// crossing's own score; so the markdown ramps from nothing, when the room leaves no way around the view wider than a
/// last step, to all of it, when it leaves one as wide as the route, with no step at a walkway's width. Other items
/// play no part in W, so closing the way behind a sofa with other pieces changes nothing. A point on a wall, or a
/// focal item the layout places, is judged in full. Each seat's finding is its lowest-scoring pair. Every seat with a
/// focal point gets a finding; the rule is not applicable only to a room with fewer than two entries or a layout with
/// no seat that has a focal point. W is searched only when a route crosses a room-fixed focal point's corridor, and the
/// prepared room keeps it for the seat's pose, so it is searched once across layouts that leave the seat where it is.
public struct RouteAvoidsSeatingRule: DesignRule {
    public let id: RuleID = "routeAvoidsSeating"
    public let name = "Routes avoid seating"
    public let severity = Severity.soft(weight: 2)
    public let rationale =
        "A way through the room should pass beside a seating group, not between the seats and what they face: walking "
        + "between a sofa and its TV or fire cuts the group in two. Where the room itself leaves no way around a fire or "
        + "a door the seat faces, the layout answers only for as much of a way around as the room leaves."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        guard context.entries.count >= 2 else {
            return [notApplicable("The room has fewer than two entries, so no route crosses it.")]
        }
        let corridors = Self.corridors(in: context)
        guard !corridors.isEmpty else { return [notApplicable("No seat faces a focal point.")] }
        var pairs: [(first: Opening, second: Opening, route: [Vec2])] = []
        for (index, first) in context.entries.enumerated() {
            for second in context.entries[(index + 1)...] {
                if let route = context.mainRoute(from: first, to: second), route.count >= 2 {
                    pairs.append((first, second, route))
                }
            }
        }
        return corridors.map { corridor in
            // Each pair's score: the crossing as the corridor reads it, times the share the layout answers for. The
            // lowest is the seat's; the first pair in entry order on a tie.
            var worst: (score: Double, length: Double, share: Double, wayAround: Double?, pair: Int)? = nil
            for (index, pair) in pairs.enumerated() {
                let length = Self.length(of: pair.route, inside: corridor.shape)
                guard length > 1e-9 else { continue }
                let crossing = SoftScore.score(
                    RuleMeasurement(key: "", name: "", value: length, unit: .meters).value,
                    ideal: constants.routeInCorridorIdeal, acceptable: constants.routeInCorridorAcceptable)
                var share = 1.0
                var wayAround: Double?
                if corridor.isRoomFixed, let widest = context.widestPath(from: pair.first, to: pair.second) {
                    let width = min(widest, constants.minimumPassageWidth)
                    let around = context.prepared.wayAround(
                        from: pair.first, to: pair.second, seat: Self.squared(corridor.seat, in: context),
                        corridor: corridor.shape)
                    wayAround = around
                    share = Self.share(wayAround: around, routeWidth: width, lastStep: constants.sidleWidth)
                }
                let score = 1 - share * (1 - crossing)
                if worst == nil || score < worst!.score - 1e-12 {
                    worst = (score, length, share, wayAround, index)
                }
            }
            return finding(
                for: corridor, worst: worst.map { ($0.score, $0.length, $0.share, $0.wayAround, pairs[$0.pair]) },
                context: context)
        }
    }

    /// The seat's footprint turned about its center to the nearest of the room's allowed directions: the way around is
    /// measured with the seat squared to the room, so turning a seat a few degrees toward the wall behind it gains
    /// nothing (fix round 3 of Task 6).
    static func squared(_ seat: PlacedItem, in context: RuleContext) -> OrientedBox {
        let box = seat.footprint
        return OrientedBox(
            center: box.center, width: box.width, depth: box.depth,
            yawDegrees: context.prepared.directions.nearest(to: seat.yawDegrees).yaw)
    }

    /// The share of a crossing before a room-fixed focal point that the layout answers for: 0 when the room, with only
    /// the seat and its corridor in it, leaves no way around wider than the last step (`sidleWidth`), 1 when it leaves
    /// one as wide as the main route is judged at, and linear between, so the score has no step at a walkway's width.
    static func share(wayAround: Double, routeWidth: Double, lastStep: Double) -> Double {
        guard routeWidth - lastStep > 1e-9 else { return wayAround >= routeWidth - 1e-9 ? 1 : 0 }
        return min(max((wayAround - lastStep) / (routeWidth - lastStep), 0), 1)
    }

    private func finding(
        for corridor: Corridor,
        worst: (
            score: Double, length: Double, share: Double, wayAround: Double?,
            pair: (first: Opening, second: Opening, route: [Vec2])
        )?,
        context: RuleContext
    ) -> RuleFinding {
        let constants = context.constants
        let between = "\(corridor.seat.name) and \(corridor.focalName)"
        let measurement = RuleMeasurement(
            key: "routeInCorridor", name: "route between \(corridor.seat.id) and \(corridor.focalID)",
            value: worst?.length ?? 0, unit: .meters,
            ideal: constants.routeInCorridorIdeal, acceptable: constants.routeInCorridorAcceptable)
        guard let worst else {
            return scored(
                "No route between entries passes between \(between).",
                itemIDs: [corridor.seat.id] + corridor.focalItemIDs, featureIDs: corridor.focalFeatureIDs,
                measurements: [measurement])
        }
        var measurements = [measurement]
        if let around = worst.wayAround {
            measurements.append(
                RuleMeasurement(
                    key: "wayAround", name: "way around \(corridor.seat.id)'s view", value: around, unit: .meters))
        }
        let pair = worst.pair
        var message =
            "The route from \(pair.first.id) to \(pair.second.id) runs \(feetAndInches(worst.length)) between \(between)"
        if let around = worst.wayAround {
            if worst.share <= 0 {
                message +=
                    ", and with the seat where it stands no way around its view is left wider than "
                    + "\(feetAndInches(around)), so it is not counted."
            } else if worst.share < 1 {
                // A share that is not exactly 1 prints as at most 99%, and one above 0 as at least 1%.
                let percent = min(99, max(1, (worst.share * 100).rounded()))
                message +=
                    "; with the seat where it stands the way around it is only \(feetAndInches(around)) wide, so "
                    + String(format: "%.0f%%", percent) + " of it counts."
            } else {
                message += "."
            }
        } else {
            message += "."
        }
        var overlays: [Overlay] = []
        if context.buildsDetail, worst.score < 1 {
            overlays.append(Overlay(.shape(corridor.shape), kind: .clearance))
            overlays.append(Overlay(.path(pair.route), kind: .walkway))
            overlays += Self.pieces(of: pair.route, inside: corridor.shape).map {
                Overlay(.segment($0), kind: .measurement)
            }
        }
        let score = (worst.score * 1e9).rounded() / 1e9
        return finding(
            score > 0 ? .pass : .fail, message, itemIDs: [corridor.seat.id] + corridor.focalItemIDs,
            openingIDs: [pair.first.id, pair.second.id] + corridor.focalOpeningIDs,
            featureIDs: corridor.focalFeatureIDs, measurements: measurements, score: score, overlays: overlays)
    }

    /// A seat's viewing corridor and what it faces.
    struct Corridor {
        var seat: PlacedItem
        var shape: ConvexShape
        var focalID: String
        var focalName: String
        var focalItemIDs: [String] = []
        var focalOpeningIDs: [String] = []
        var focalFeatureIDs: [String] = []

        /// Whether the room fixes the focal point (a fixed feature or an opening) rather than the layout. A point on a
        /// wall is the layout's choice, like an item it places (fix round 2 of Task 6).
        var isRoomFixed: Bool {
            !focalFeatureIDs.isEmpty || !focalOpeningIDs.isEmpty
        }
    }

    /// The viewing corridor of each conversation, media and reading zone's primary seat, in zone order.
    static func corridors(in context: RuleContext) -> [Corridor] {
        let purposes: Set<ZonePurpose> = [.conversation, .media, .reading]
        return context.layout.zones.filter { purposes.contains($0.purpose) }.compactMap { zone -> Corridor? in
            guard let focalPoint = zone.focalPoint, let focal = context.focalPosition(of: zone),
                let seat = context.primarySeat(in: zone)
            else { return nil }
            let front = seat.footprint.frontEdge
            var corridor = Corridor(seat: seat, shape: ConvexShape(vertices: []), focalID: "", focalName: "")
            var far = [focal]
            switch focalPoint {
            case .item(let id):
                guard let item = context.layout.item(id) else { return nil }
                far = [item.footprint.frontEdge.a, item.footprint.frontEdge.b]
                (corridor.focalID, corridor.focalName, corridor.focalItemIDs) = (id, item.name, [id])
            case .opening(let id):
                (corridor.focalID, corridor.focalName, corridor.focalOpeningIDs) = (id, id, [id])
            case .feature(let id):
                (corridor.focalID, corridor.focalName, corridor.focalFeatureIDs) = (id, id, [id])
            case .wallPoint(let wallID, _):
                (corridor.focalID, corridor.focalName) = (wallID, "the focal point on \(wallID)")
            }
            corridor.shape = ConvexShape.hull(of: [front.a, front.b] + far)
            return corridor.shape.vertices.count >= 3 ? corridor : nil
        }
    }

    /// The length of `route` inside `shape`.
    static func length(of route: [Vec2], inside shape: ConvexShape) -> Double {
        zip(route, route.dropFirst()).reduce(0) { $0 + shape.lengthInside(Segment(a: $1.0, b: $1.1)) }
    }

    /// The stretches of `route` inside `shape`, for the plan.
    static func pieces(of route: [Vec2], inside shape: ConvexShape) -> [Segment] {
        zip(route, route.dropFirst()).compactMap { shape.clipped(Segment(a: $0, b: $1)) }
    }
}

extension RouteAvoidsSeatingRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "routeInCorridor", unit: .meters, ideal: c.routeInCorridorIdeal,
                acceptable: c.routeInCorridorAcceptable,
                constants: ["routeInCorridorIdeal", "routeInCorridorAcceptable"]),
            RuleThreshold(key: "wayAround", unit: .meters, constants: ["sidleWidth", "minimumPassageWidth"]),
        ]
    }

    public var constantsRead: [String] {
        ["routeInCorridorIdeal", "routeInCorridorAcceptable"] + ContextConstants.routes
    }
}
