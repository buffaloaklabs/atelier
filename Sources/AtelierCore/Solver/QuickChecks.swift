import Foundation

/// The geometric hard rules for one item, cheaply, so the solver can drop a pose before a full evaluation.
///
/// Each check reads what its rule reads, with the prepared room's shapes, and fails exactly when that rule's finding
/// about this item fails (`quickChecksAgreeWithTheRuleEngine`), so the solver never rejects a pose the rule engine would
/// accept. Bounding boxes are compared first and only overlapping ones measured. `passageConnectivity` needs routes and
/// is left to the rule engine.
public enum QuickChecks {
    /// The first of `containment`, `noOverlap`, `fixedFeatureClear`, `doorSwingClear`, `doorApproachClear`,
    /// `fireplaceClear` and `surfaceSupported`, in catalog order, that fails for `item` placed among `others` in `room`;
    /// `nil` when none does.
    ///
    /// As the rules read them: a floor item (rugs included) may poke `containmentTolerance` (1 cm) through the outline,
    /// and a wall-mounted item must face out of a wall within `wallMountAngleTolerance` (5°) with its back within
    /// `wallMountTolerance` (5 cm) and not hang across a door, passage, window or closet door in it; surface items are
    /// not contained. Two items of kinds that occupy the floor (not rugs) collide when their height ranges intersect and
    /// their footprints penetrate by more than `containmentTolerance` of depth. The other four read only floor-occupying
    /// items: `fixedFeatureClear` the features that block the floor, `doorApproachClear` every door, passage and closet
    /// door (never a fixed feature), and `fireplaceClear` the fireplaces' clear areas. `surfaceSupported` reads only
    /// surface items: a ceiling light does not pass through the ceiling, and any other rests on a piece among `others`
    /// or on a built-in.
    public static func rejects(_ item: PlacedItem, among others: [PlacedItem], in room: PreparedRoom) -> RuleID? {
        let c = room.constants
        let shape = item.footprint.shape
        let bounds = shape.boundingBox
        if !contained(item, shape: shape, bounds: bounds, in: room) { return "containment" }
        if item.kind.occupiesFloor {
            for other in others
            where other.id != item.id && other.kind.occupiesFloor && heightsOverlap(item, other) {
                let otherShape = other.footprint.shape
                guard bounds.intersects(otherShape.boundingBox, by: c.containmentTolerance) else { continue }
                if let push = shape.minimumTranslation(awayFrom: otherShape),
                    push.length > c.containmentTolerance + 1e-9,
                    !sharesSeat(item, other, among: others, tolerance: c.restingTolerance)
                {
                    return "noOverlap"
                }
            }
        }
        if item.occupiesFloor, let rule = floorRules(item, shape: shape, bounds: bounds, in: room) { return rule }
        if item.mount == .surface, !supported(item, among: others, in: room) { return "surfaceSupported" }
        return nil
    }

    /// Whether one of the two stands on the other's seat or mattress, as `noOverlap` reads it.
    private static func sharesSeat(
        _ item: PlacedItem, _ other: PlacedItem, among others: [PlacedItem], tolerance: Double
    ) -> Bool {
        let seats = Resting.seats(under: others.filter { $0.id != item.id } + [item], tolerance: tolerance)
        return seats[item.id]?.contains(other.id) == true || seats[other.id]?.contains(item.id) == true
    }

    /// `fixedFeatureClear`, `doorSwingClear`, `doorApproachClear` and `fireplaceClear` for a floor-occupying item, the
    /// first that fails in catalog order.
    private static func floorRules(_ item: PlacedItem, shape: ConvexShape, bounds: BoundingBox, in room: PreparedRoom)
        -> RuleID?
    {
        for feature in room.blockingFeatures {
            let featureShape = feature.footprint.shape
            if bounds.intersects(featureShape.boundingBox, by: 0),
                shape.minimumTranslation(awayFrom: featureShape) != nil
            {
                return "fixedFeatureClear"
            }
        }
        for opening in room.room.openings {
            for sector in room.swingSectors[opening.id] ?? []
            where bounds.intersects(sector.boundingBox, by: 0) && shape.minimumTranslation(awayFrom: sector) != nil {
                return "doorSwingClear"
            }
        }
        for opening in room.room.openings where opening.isWalkable(maximumSill: room.constants.walkableSillMaximum) {
            guard let area = room.approachAreas[opening.id], bounds.intersects(area.boundingBox, by: 0) else {
                continue
            }
            if area.clipped(to: shape).area > 1e-9 { return "doorApproachClear" }
        }
        for feature in room.room.fixedFeatures where feature.kind == .fireplace {
            guard let area = room.fireplaceAreas[feature.id]?.area, bounds.intersects(area.boundingBox, by: 0) else {
                continue
            }
            if area.clipped(to: shape).area > 1e-9 { return "fireplaceClear" }
        }
        return nil
    }

    /// `surfaceSupported`'s reading for one surface item: a ceiling light's top at most `restingTolerance` above the
    /// ceiling, at any drop below it; any other surface item resting on a piece among `others` (`Resting.supports`) or,
    /// placed by a person, on a built-in (`Resting.builtIn`, decision 1843).
    private static func supported(_ item: PlacedItem, among others: [PlacedItem], in room: PreparedRoom) -> Bool {
        let tolerance = room.constants.restingTolerance
        if item.kind == .ceilingLight {
            return room.room.ceilingHeight - (item.elevation + item.size.height) >= -tolerance - 1e-9
        }
        let items = others.filter { $0.id != item.id } + [item]
        return Resting.supports(of: items, tolerance: tolerance)[item.id] != nil
            || Resting.builtIn(under: item, in: room.room, tolerance: tolerance) != nil
    }

    /// `containment`'s reading for one item.
    private static func contained(_ item: PlacedItem, shape: ConvexShape, bounds: BoundingBox, in room: PreparedRoom)
        -> Bool
    {
        let c = room.constants
        switch item.mount {
        case .surface:
            return true
        case .floor:
            guard room.outline.boundingBox.contains(bounds, within: c.containmentTolerance) else { return false }
            return room.outline.contains(shape, tolerance: c.containmentTolerance)
        case .wall:
            let back = item.footprint.backEdge
            let forward = item.footprint.forward
            let limit = cos(c.wallMountAngleTolerance * .pi / 180)
            let nearest = room.room.walls.compactMap { wall -> (wall: Wall, gap: Double)? in
                guard forward.dot(wall.inwardNormal) >= limit else { return nil }
                return (wall, max(wall.segment.distance(to: back.a), wall.segment.distance(to: back.b)))
            }
            .min { $0.gap < $1.gap }
            guard let nearest, nearest.gap <= c.wallMountTolerance else { return false }
            return !hangsAcrossAnOpening(item, shape: shape, on: nearest.wall, in: room.room)
        }
    }

    /// Whether a wall-mounted item's span along `wall` and its height range both overlap an opening in that wall, as
    /// `containment` reads it.
    private static func hangsAcrossAnOpening(_ item: PlacedItem, shape: ConvexShape, on wall: Wall, in room: Room)
        -> Bool
    {
        let segment = wall.segment
        let direction = segment.direction
        let along = shape.vertices.map { ($0 - segment.a).dot(direction) }
        guard let low = along.min(), let high = along.max() else { return false }
        return room.openings.contains { opening in
            guard opening.wallID == wall.id else { return false }
            let overlap = min(high, opening.offset + opening.width) - max(low, opening.offset)
            let bottom = max(item.elevation, opening.sillHeight)
            let top = min(item.elevation + item.size.height, opening.sillHeight + opening.height)
            return overlap > 1e-9 && top - bottom > 1e-9
        }
    }

    /// `noOverlap`'s height test: the ranges `elevation ..< elevation + height` intersect.
    private static func heightsOverlap(_ first: PlacedItem, _ second: PlacedItem) -> Bool {
        first.elevation < second.elevation + second.size.height - 1e-9
            && second.elevation < first.elevation + first.size.height - 1e-9
    }
}

extension BoundingBox {
    /// Whether the two boxes overlap once each is grown by `margin` (a prefilter: boxes apart by more cannot touch).
    func intersects(_ other: BoundingBox, by margin: Double) -> Bool {
        min.x <= other.max.x + margin + 1e-9 && other.min.x <= max.x + margin + 1e-9
            && min.z <= other.max.z + margin + 1e-9 && other.min.z <= max.z + margin + 1e-9
    }

    /// Whether `other` lies inside this box grown by `margin`.
    func contains(_ other: BoundingBox, within margin: Double) -> Bool {
        other.min.x >= min.x - margin - 1e-9 && other.max.x <= max.x + margin + 1e-9
            && other.min.z >= min.z - margin - 1e-9 && other.max.z <= max.z + margin + 1e-9
    }
}
