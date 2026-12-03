import Foundation

/// A ceiling light hangs over the middle of what it lights: a dining table's center, the middle of a seating group, or
/// the room's center.
///
/// Each light is judged against every one of these and takes the best score, so a light lights whatever it hangs best
/// centered over, and the reading has no step as it moves from one to another (a maximum of readings without steps):
/// - A dining table: the light's offset from the table's center across the table, ideally at most 0.08 m and scoring 0
///   at 0.15 m, and along it, ideally at most 0.08 m and scoring 0 at 0.30 m.
/// - A zone's group, for each zone with a floor item: the center of the box, square to the room's main direction, around
///   the footprints of the zone's floor items (not rugs), the offset along each of the box's sides scored as a share of
///   the box's extent that way, the larger of the two, ideally at most 0.10 and scoring 0 at 0.25. A seating group is the usual one; a bed's or a storage wall's zone counts too,
///   so a long room's second light over its entry's console and shelves is judged against them, not the seating.
/// - The room: its center, the outline's centroid, the offset a share of the extent of the box around the outline,
///   square to the room's main direction, read the same way with the same ranges.
///
/// Readings chosen here: the best of them, rather than the light's zone, since a light hangs over what it lights
/// whether or not the layout names a zone for it, and many lights have none; the box's extent scales the offset, so a
/// small reading nook's light is held closer than a large group's, and along a long room's length a light may stand
/// further from its middle than across it (the research gave a share of the short side, which in a room 3.2 by 6.5 m
/// would hold a light to 0.32 m of its middle along its length). Two lights over one table or group are each judged against it, so only one can be centered there. An
/// L-shaped room's centroid can fall in a corner of its main area. The overlay draws, for a light scoring under 1, the
/// line to the center it is judged against.
public struct CeilingLightCenteredRule: DesignRule {
    public let id: RuleID = "ceilingLightCentered"
    public let name = "Ceiling light centered"
    public let severity = Severity.soft(weight: 1)
    public let rationale =
        "A ceiling light belongs over the middle of what it lights, the dining table or the seating group, or the room "
        + "when it lights the whole room; one off to the side makes the room feel awkward."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let lights = context.layout.items.filter { $0.kind == .ceilingLight }
        guard !lights.isEmpty else { return [notApplicable("No ceiling light.")] }
        let zones = context.layout.zones.sorted { $0.id < $1.id }.compactMap { zone -> (Zone, [PlacedItem])? in
            let members = context.items(in: zone).filter { $0.mount == .floor && $0.occupiesFloor }
            return members.isEmpty ? nil : (zone, members)
        }
        let tables = context.layout.items.filter { $0.mount == .floor && $0.kind == .diningTable }
        return lights.map { light in
            var candidates: [RuleFinding] = []
            if !tables.isEmpty { candidates.append(overTable(light, tables: tables, context)) }
            for (zone, members) in zones {
                candidates.append(
                    overCenter(
                        light, of: members.flatMap(\.footprint.corners), center: nil, key: "groupShare",
                        subject: "the middle of zone '\(zone.id)'", context))
            }
            candidates.append(
                overCenter(
                    light, of: context.outline.vertices, center: context.outline.centroid, key: "roomShare",
                    subject: "the room's center", context))
            return candidates.reduce(candidates[0]) { ($1.score ?? 0) > ($0.score ?? 0) + 1e-12 ? $1 : $0 }
        }
    }

    /// The light judged against the table of `tables` it scores best against, the lower ID on a tie.
    private func overTable(_ light: PlacedItem, tables: [PlacedItem], _ context: RuleContext) -> RuleFinding {
        let c = context.constants
        let readings = tables.sorted { $0.id < $1.id }.map {
            table -> (
                table: PlacedItem, across: RuleMeasurement,
                along: RuleMeasurement, score: Double
            ) in
            let box = table.footprint
            let long = table.size.width >= table.size.depth ? box.right : box.forward
            let short = table.size.width >= table.size.depth ? box.forward : box.right
            let offset = light.position - table.position
            let across = RuleMeasurement(
                key: "tableAcross", name: "offset across \(table.id) from its center", value: abs(offset.dot(short)),
                unit: .meters, ideal: c.ceilingLightTableOffsetIdeal, acceptable: c.ceilingLightTableAcrossAcceptable)
            let along = RuleMeasurement(
                key: "tableAlong", name: "offset along \(table.id) from its center", value: abs(offset.dot(long)),
                unit: .meters, ideal: c.ceilingLightTableOffsetIdeal, acceptable: c.ceilingLightTableAlongAcceptable)
            let score = min(
                SoftScore.score(
                    across.value, ideal: c.ceilingLightTableOffsetIdeal,
                    acceptable: c.ceilingLightTableAcrossAcceptable),
                SoftScore.score(
                    along.value, ideal: c.ceilingLightTableOffsetIdeal,
                    acceptable: c.ceilingLightTableAlongAcceptable))
            return (table, across, along, score)
        }
        let best = readings.reduce(readings[0]) { $1.score > $0.score + 1e-12 ? $1 : $0 }
        var overlays: [Overlay] = []
        if context.buildsDetail, best.score < 1 {
            overlays.append(Overlay(.segment(Segment(a: light.position, b: best.table.position)), kind: .measurement))
        }
        return scored(
            "\(light.name) hangs \(best.across.described) across and \(best.along.described) along "
                + "\(best.table.name) from its center.",
            itemIDs: [light.id], measurements: [best.across, best.along], overlays: overlays)
    }

    /// The light judged against `center`, or the middle of the box around `points` when `center` is `nil`: along each of
    /// the box's two sides, square to the room's main direction, its offset as a share of the box's extent that way, the
    /// larger of the two.
    private func overCenter(
        _ light: PlacedItem, of points: [Vec2], center: Vec2?, key: String, subject: String, _ context: RuleContext
    ) -> RuleFinding {
        let c = context.constants
        // `mainDirection` is an angle from +x, not a yaw; as a yaw it is `90 − mainDirection`, as the proposer reads it.
        let u = Vec2(x: 0, z: 1).rotated(byDegrees: 90 - context.prepared.directions.mainDirection)
        let v = Vec2(x: u.z, z: -u.x)
        let us = points.map { $0.dot(u) }
        let vs = points.map { $0.dot(v) }
        guard let uLow = us.min(), let uHigh = us.max(), let vLow = vs.min(), let vHigh = vs.max() else {
            return notApplicable("Nothing to center \(light.id) on.")
        }
        let middle = center ?? (u * ((uLow + uHigh) / 2) + v * ((vLow + vHigh) / 2))
        let offset = light.position - middle
        func share(_ along: Vec2, _ extent: Double) -> Double {
            let off = abs(offset.dot(along))
            return extent > 1e-9 ? off / extent : (off > 1e-9 ? .infinity : 0)
        }
        let value = max(share(u, uHigh - uLow), share(v, vHigh - vLow))
        let measurement = RuleMeasurement(
            key: key, name: "offset from \(subject) as a share of its extent", value: value, unit: .ratio,
            ideal: c.ceilingLightCenterShareIdeal, acceptable: c.ceilingLightCenterShareAcceptable)
        var overlays: [Overlay] = []
        if context.buildsDetail,
            SoftScore.score(
                value, ideal: c.ceilingLightCenterShareIdeal, acceptable: c.ceilingLightCenterShareAcceptable)
                < 1
        {
            overlays.append(Overlay(.segment(Segment(a: light.position, b: middle)), kind: .measurement))
        }
        return scored(
            "\(light.name) hangs \(feetAndInches(offset.length)) from \(subject), \(measurement.described) of its "
                + "extent.",
            itemIDs: [light.id], measurements: [measurement], overlays: overlays)
    }
}

extension CeilingLightCenteredRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "tableAcross", unit: .meters, ideal: c.ceilingLightTableOffsetIdeal,
                acceptable: c.ceilingLightTableAcrossAcceptable,
                constants: ["ceilingLightTableOffsetIdeal", "ceilingLightTableAcrossAcceptable"]),
            RuleThreshold(
                key: "tableAlong", unit: .meters, ideal: c.ceilingLightTableOffsetIdeal,
                acceptable: c.ceilingLightTableAlongAcceptable,
                constants: ["ceilingLightTableOffsetIdeal", "ceilingLightTableAlongAcceptable"]),
            RuleThreshold(
                key: "groupShare", unit: .ratio, ideal: c.ceilingLightCenterShareIdeal,
                acceptable: c.ceilingLightCenterShareAcceptable,
                constants: ["ceilingLightCenterShareIdeal", "ceilingLightCenterShareAcceptable"]),
            RuleThreshold(
                key: "roomShare", unit: .ratio, ideal: c.ceilingLightCenterShareIdeal,
                acceptable: c.ceilingLightCenterShareAcceptable,
                constants: ["ceilingLightCenterShareIdeal", "ceilingLightCenterShareAcceptable"]),
        ]
    }

    public var constantsRead: [String] {
        [
            "ceilingLightTableOffsetIdeal", "ceilingLightTableAcrossAcceptable", "ceilingLightTableAlongAcceptable",
            "ceilingLightCenterShareIdeal", "ceilingLightCenterShareAcceptable",
        ]
    }
}
