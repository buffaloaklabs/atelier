import Foundation

/// The largest empty circle that touches no item, wall or walkway covers at most 25% of the floor.
///
/// Every floor item counts, rugs included, since a rug marks floor as used. The walkways are the primary walkways of
/// `primaryWalkway`: the routes a walkway 0.61 m wide takes between entries and from the main entry to each zone's best
/// access point (`RuleContext.bestAccess(to:from:)`), each widened to that width. A route to an access point stops
/// where the walkway arrives at the item's grown use zone. The disc is the largest value of the room's clearance field
/// with the rugs and walkways added as obstacles (doorways count as open, as they do for every route).
public struct DeadZoneRule: DesignRule {
    public let id: RuleID = "deadZone"
    public let name = "No dead zones"
    public let severity = Severity.soft(weight: 1)
    public let rationale = "A large patch of floor that nothing uses and nobody crosses makes a room feel unfinished."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let constants = context.constants
        let floorItems = context.layout.items.filter { $0.mount == .floor }
        guard !floorItems.isEmpty else { return [notApplicable("No floor items.")] }
        // Rugs mark floor as used, and walkways are widened to their width.
        var obstacles = floorItems.filter { !$0.occupiesFloor }.map(\.footprint.shape)
        let width = constants.minimumPassageWidth
        for route in walkways(in: context, width: width) {
            for (from, to) in zip(route, route.dropFirst()) where from.distance(to: to) > 1e-9 {
                obstacles.append(
                    OrientedBox(
                        center: (from + to) * 0.5, width: width, depth: from.distance(to: to) + width,
                        yawDegrees: yawDegrees(of: to - from)
                    ).shape)
            }
        }
        let disc = context.field.largestEmptyDisc(additionalObstacles: obstacles)
        let measurement = RuleMeasurement(
            key: "emptyCircleShare", name: "largest empty circle",
            value: Double.pi * disc.radius * disc.radius / context.outline.area,
            unit: .ratio, ideal: constants.deadZoneIdeal, acceptable: constants.deadZoneAcceptable)
        let circle = ConvexShape(
            vertices: (0..<24).map { disc.center + Sector.direction(atDegrees: Double($0) * 15) * disc.radius })
        return [
            scored(
                "The largest open circle, \(feetAndInches(disc.radius * 2)) across, covers "
                    + "\(String(format: "%.0f", measurement.value * 100))% of the floor.",
                measurements: [
                    measurement,
                    RuleMeasurement(key: "emptyCircleRadius", name: "radius", value: disc.radius, unit: .meters),
                ],
                overlays: disc.radius > 0 ? [Overlay(.shape(circle), kind: .measurement)] : [])
        ]
    }

    private func walkways(in context: RuleContext, width: Double) -> [[Vec2]] {
        guard let main = context.mainEntry else { return [] }
        var routes = context.layout.zones.compactMap { zone in
            context.bestAccess(to: zone, from: main).flatMap { context.walkway(from: main, to: $0.point, width: width) }
        }
        for (index, first) in context.entries.enumerated() {
            for second in context.entries[(index + 1)...] {
                if let route = context.walkway(from: first, to: second, width: width) { routes.append(route) }
            }
        }
        return routes
    }
}

extension DeadZoneRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "emptyCircleShare", unit: .ratio, ideal: c.deadZoneIdeal, acceptable: c.deadZoneAcceptable,
                constants: ["deadZoneIdeal", "deadZoneAcceptable"]),
            RuleThreshold(key: "emptyCircleRadius", unit: .meters),
        ]
    }

    public var constantsRead: [String] {
        ["deadZoneIdeal", "deadZoneAcceptable"] + ContextConstants.routes
    }
}
