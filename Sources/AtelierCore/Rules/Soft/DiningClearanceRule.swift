import Foundation

/// A dining table has at least 0.91 m of clear floor on every side, from its edge to the nearest wall or item other
/// than its own chairs (dining chairs within 0.5 m of it), and at least 1.22 m on a side where a walkway passes behind
/// its diners.
///
/// A side behind whose diners a walkway passes is judged in two tiers (decisions 272 and 273): 1.22 m, Panero and
/// Zelnik's minimum for one lane of circulation behind a seated diner, scores 1; 0.91 m, their minimum with nobody
/// passing and the figure before, scores `twoTierKneeScore`; 0.76 m scores 0; linear between. Any other side scores 1
/// from 0.91 m, as before.
///
/// Where a walkway passes is read from the room alone (decision 273): the room's own routes between each pair of its
/// entries, in the room with its fixed features and no furniture (`PreparedRoom.entryRoutes`), the line people walk
/// between two doors that a layout has to make way for. For each side, behind each dining chair standing along it, the
/// band from the table's edge out to `diningClearanceWalkwayIdeal`'s 1.22 m, as long as the chair runs along the edge,
/// is crossed by those routes; the walkway's share of the side is the largest, over its chairs, of how much of the
/// edge the chair runs along over `edgeOverlapRamp` (at most 1) times the length of route inside its band over
/// `diningWalkwayRamp` (at most 1). The side scores `share × two-tier + (1 − share) × one-tier`, and the table its
/// worst side. Every piece of that moves without a step as the table or a chair moves, since the routes do not move
/// with the furniture: a chair sliding off the edge, or a band sliding off a route, fades the walkway out.
///
/// Readings chosen here, and what they miss: the layout's own routes were not used, since a route switches sides of a
/// table as items move, which makes a step, and a walkway squeezed below a route's width behind the chairs would no
/// longer pass there, so a tighter side would score better; a room with one entry has no walkway behind any diner,
/// and a route from the entry to another zone (the sofa past the table) is not read. A table standing on the route
/// between two doors has the route through both of its long sides' bands, and both are judged by the walkway's
/// figure, since a diner on either side may have someone pass behind. A side with no chair along it is judged as
/// before, since nobody is seated there to pass behind.
public struct DiningClearanceRule: DesignRule {
    public let id: RuleID = "diningClearance"
    public let name = "Dining clearance"
    public let severity = Severity.soft(weight: 3)
    public let rationale =
        "Diners need room to pull their chairs out and sit down, and more where the way between two doors passes "
        + "behind them, so others can walk behind a seated diner. That way is the room's own route between its "
        + "entries, read with no furniture in the room; a route from an entry to a seating group or other area is not "
        + "counted."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let tables = context.layout.items.filter { $0.kind == .diningTable && $0.mount == .floor }
        guard !tables.isEmpty else { return [notApplicable("No dining table.")] }
        let routes = context.prepared.entryRoutes
        let seats = context.layout.items.filter { $0.kind == .diningChair && $0.mount == .floor }
        return tables.map { table in
            let box = table.footprint
            let chairs = seats.filter {
                $0.footprint.shape.distance(to: box.shape) <= constants.diningChairReach
            }
            let ignoring = Set([table.id] + chairs.map(\.id))
            let sides = [
                (name: "front", edge: box.frontEdge, outward: box.forward),
                (name: "back", edge: box.backEdge, outward: -box.forward),
                (name: "left", edge: box.leftEdge, outward: -box.right),
                (name: "right", edge: box.rightEdge, outward: box.right),
            ]
            let readings = sides.map { side in
                (
                    name: side.name,
                    clear: context.clearDistance(from: side.edge, direction: side.outward, ignoring: ignoring),
                    share: Self.walkwayShare(
                        behind: side.edge, outward: side.outward, seats: seats, routes: routes, constants)
                )
            }
            let clear = readings.map(\.clear).min() ?? 0
            let measurement = RuleMeasurement(
                key: "clearAround", name: "clear around the table", value: clear, unit: .meters,
                ideal: constants.diningClearanceIdeal,
                acceptable: constants.diningClearanceAcceptable)
            let message = "\(table.name) has \(measurement.described) clear on its tightest side"
            let itemIDs = [table.id] + chairs.map(\.id)
            guard readings.contains(where: { $0.share > 0 }) else {
                // No walkway passes behind a diner: the finding is exactly what it was before decision 273.
                return scored(message + ".", itemIDs: itemIDs, measurements: [measurement])
            }
            let plain = { (value: Double) in
                SoftScore.score(
                    value, ideal: constants.diningClearanceIdeal, acceptable: constants.diningClearanceAcceptable)
            }
            let knee = Self.walkwayKnee(constants)
            let tiered = { (value: Double) in
                SoftScore.score(
                    value, ideal: constants.diningClearanceWalkwayIdeal,
                    acceptable: constants.diningClearanceAcceptable, knee: knee)
            }
            let scores = readings.map { $0.share * tiered($0.clear) + (1 - $0.share) * plain($0.clear) }
            // The walkway side reported: the lowest-scoring side a walkway passes, the first in side order on a tie.
            var worst: Int?
            for index in readings.indices where readings[index].share > 0 {
                if worst == nil || scores[index] < scores[worst!] - 1e-12 { worst = index }
            }
            let side = readings[worst ?? 0]
            let behind = RuleMeasurement(
                key: "clearBehindDiners", name: "clear behind the diners on the \(side.name) side", value: side.clear,
                unit: .meters, ideal: constants.diningClearanceWalkwayIdeal,
                acceptable: constants.diningClearanceAcceptable, knee: knee)
            var measurements = [measurement, behind]
            if side.share < 1 - 1e-9 {
                measurements.append(
                    RuleMeasurement(
                        key: "walkwayShare", name: "share of a walkway behind the \(side.name) side",
                        value: side.share, unit: .ratio))
            }
            let total = ((scores.min() ?? 1) * 1e9).rounded() / 1e9
            return finding(
                total > 0 ? .pass : .fail,
                message + "; a walkway passes behind the diners on its \(side.name) side, which has "
                    + "\(behind.described).",
                itemIDs: itemIDs, measurements: measurements, score: total)
        }
    }

    /// How far a walkway passes behind the diners along `edge`: the largest, over the dining chairs along it, of the
    /// share of the edge the chair runs along (`EdgeBand`, over `edgeOverlapRamp`) times the length of `routes` inside
    /// the band behind it, from the edge out to `diningClearanceWalkwayIdeal`'s lower bound and as long as the chair
    /// runs along the edge, over `diningWalkwayRamp`, each at most 1.
    static func walkwayShare(
        behind edge: Segment, outward: Vec2, seats: [PlacedItem], routes: [[Vec2]], _ c: RuleConstants
    ) -> Double {
        let depth = c.diningClearanceWalkwayIdeal.lowerBound
        guard !routes.isEmpty, depth > 1e-9, edge.length > 1e-9 else { return 0 }
        let along = (edge.b - edge.a).normalized
        var share = 0.0
        for seat in seats {
            guard
                let band = EdgeBand.reading(
                    of: Polygon(vertices: seat.footprint.shape.vertices), beyond: edge, outward: outward, depth: depth)
            else { continue }
            let seated = EdgeBand.share(band.length, ramp: c.edgeOverlapRamp)
            guard seated > 0 else { continue }
            let a = edge.a + along * band.low
            let b = edge.a + along * band.high
            let behind = ConvexShape(vertices: [a, b, b + outward * depth, a + outward * depth])
            let length = routes.map { RouteAvoidsSeatingRule.length(of: $0, inside: behind) }.max() ?? 0
            let walked = c.diningWalkwayRamp > 1e-9 ? min(length / c.diningWalkwayRamp, 1) : (length > 1e-9 ? 1 : 0)
            share = max(share, seated * walked)
        }
        return (share * 1e9).rounded() / 1e9
    }

    /// The walkway tier's knee: the side clearance with nobody passing, `diningClearanceIdeal`'s lower bound, scoring
    /// `twoTierKneeScore`.
    static func walkwayKnee(_ c: RuleConstants) -> SoftScore.Knee {
        SoftScore.Knee(value: c.diningClearanceIdeal.lowerBound, score: c.twoTierKneeScore)
    }
}

extension DiningClearanceRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearAround", unit: .meters, ideal: c.diningClearanceIdeal,
                acceptable: c.diningClearanceAcceptable,
                constants: ["diningClearanceIdeal", "diningClearanceAcceptable"]),
            RuleThreshold(
                key: "clearBehindDiners", unit: .meters, ideal: c.diningClearanceWalkwayIdeal,
                acceptable: c.diningClearanceAcceptable, knee: Self.walkwayKnee(c),
                constants: [
                    "diningClearanceWalkwayIdeal", "diningClearanceIdeal", "twoTierKneeScore",
                    "diningClearanceAcceptable",
                ]),
            RuleThreshold(
                key: "walkwayShare", unit: .ratio,
                constants: ["diningWalkwayRamp", "edgeOverlapRamp", "diningClearanceWalkwayIdeal"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "diningClearanceIdeal", "diningClearanceAcceptable", "diningClearanceWalkwayIdeal", "twoTierKneeScore",
            "diningWalkwayRamp", "edgeOverlapRamp", "diningChairReach", "minimumPassageWidth", "gridCellSize",
        ] + ContextConstants.sweeps + ContextConstants.entries
    }
}
