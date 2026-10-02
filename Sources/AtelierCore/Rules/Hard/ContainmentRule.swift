import Foundation

/// Every floor item's footprint lies inside the room outline, and every wall-mounted item sits on a wall, clear of the
/// doors, passages and windows in it: a TV hung across a window fails, art hung above a door passes.
///
/// Rugs are floor items here, since a rug through a wall is as wrong as a sofa through one. Surface-mounted items rest
/// on other items (or, for a ceiling light, on the ceiling) and are not checked.
public struct ContainmentRule: DesignRule {
    public let id: RuleID = "containment"
    public let name = "Inside the room"
    public let severity = Severity.hard
    public let rationale =
        "Furniture has to fit inside the walls; the scan is geometric truth and nothing moves a wall. Wall-mounted "
        + "pieces such as a TV or art hang flat on a wall."

    public init() {}

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let tolerance = context.constants.containmentTolerance
        var findings: [RuleFinding] = []
        for item in context.layout.items {
            switch item.mount {
            case .floor:
                let shape = item.footprint.shape
                let outside = depthOutside(shape, of: context.outline)
                let inside = context.outline.contains(shape, tolerance: tolerance)
                let measurement = RuleMeasurement(
                    key: "outside", name: "distance outside the room", value: outside, unit: .meters,
                    acceptable: 0...tolerance)
                findings.append(
                    inside
                        ? finding(
                            .pass, "\(item.name) is inside the room.", itemIDs: [item.id], measurements: [measurement])
                        : finding(
                            .fail, "\(item.name) runs \(feetAndInches(outside)) outside the room.",
                            itemIDs: [item.id], measurements: [measurement],
                            overlays: [Overlay(.shape(shape), kind: .violation)]))
            case .wall:
                findings.append(wallFinding(for: item, in: context))
            case .surface:
                continue
            }
        }
        return findings.isEmpty ? [notApplicable("No floor or wall items.")] : findings
    }

    private func wallFinding(for item: PlacedItem, in context: RuleContext) -> RuleFinding {
        let back = item.footprint.backEdge
        let forward = item.footprint.forward
        let limit = cos(context.constants.wallMountAngleTolerance * .pi / 180)
        // The gap from the back edge's farther corner to each wall the item faces out of.
        let gaps = context.room.walls.compactMap { wall -> (wall: Wall, gap: Double)? in
            guard forward.dot(wall.inwardNormal) >= limit else { return nil }
            return (wall, max(wall.segment.distance(to: back.a), wall.segment.distance(to: back.b)))
        }
        let nearest = gaps.min { $0.gap < $1.gap }
        let gap = nearest?.gap ?? .infinity
        let measurement = RuleMeasurement(
            key: "wallGap", name: "gap between its back and the wall", value: gap, unit: .meters,
            acceptable: 0...context.constants.wallMountTolerance)
        if let nearest, gap <= context.constants.wallMountTolerance {
            if let blocked = openingCovered(by: item, on: nearest.wall, in: context.room) {
                return finding(
                    .fail,
                    "\(item.name) hangs across \(blocked.opening.id) on \(nearest.wall.id), "
                        + "\(feetAndInches(blocked.overlap)) of it along the wall.",
                    itemIDs: [item.id], openingIDs: [blocked.opening.id],
                    measurements: [
                        measurement,
                        RuleMeasurement(
                            key: "openingOverlap", name: "overlap with \(blocked.opening.id) along the wall",
                            value: blocked.overlap,
                            unit: .meters, acceptable: 0...0),
                    ],
                    overlays: [Overlay(.shape(item.footprint.shape), kind: .violation)])
            }
            return finding(
                .pass, "\(item.name) hangs on \(nearest.wall.id).", itemIDs: [item.id], measurements: [measurement])
        }
        return finding(
            .fail, "\(item.name) is wall-mounted but its back is not on a wall it faces away from.",
            itemIDs: [item.id], measurements: [measurement],
            overlays: [Overlay(.shape(item.footprint.shape), kind: .violation)])
    }
}

/// The first door, passage, window or closet door on `wall` that a wall-mounted `item` hangs across: its span along the
/// wall overlaps the opening's and its height range (`elevation ..< elevation + height`) overlaps the opening's
/// (`sillHeight ..< sillHeight + height`). Art above a door clears it. `overlap` is the shared span along the wall.
private func openingCovered(by item: PlacedItem, on wall: Wall, in room: Room) -> (opening: Opening, overlap: Double)? {
    let segment = wall.segment
    let direction = segment.direction
    let along = item.footprint.shape.vertices.map { ($0 - segment.a).dot(direction) }
    guard let low = along.min(), let high = along.max() else { return nil }
    for opening in room.openings where opening.wallID == wall.id {
        let overlap = min(high, opening.offset + opening.width) - max(low, opening.offset)
        let bottom = max(item.elevation, opening.sillHeight)
        let top = min(item.elevation + item.size.height, opening.sillHeight + opening.height)
        if overlap > 1e-9 && top - bottom > 1e-9 { return (opening, overlap) }
    }
    return nil
}

/// How far `shape` reaches outside `outline`: the largest distance from the outline of any of its vertices or of
/// points every 5 cm along its edges that lie outside. 0 when it is inside.
func depthOutside(_ shape: ConvexShape, of outline: Polygon) -> Double {
    var deepest = 0.0
    for edge in shape.edges {
        let steps = max(1, Int((edge.length / 0.05).rounded(.up)))
        for step in 0...steps {
            let point = edge.a + (edge.b - edge.a) * (Double(step) / Double(steps))
            if !outline.contains(point) {
                deepest = max(deepest, outline.distanceToBoundary(from: point))
            }
        }
    }
    return deepest
}

extension ContainmentRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "outside", unit: .meters, acceptable: 0...c.containmentTolerance,
                constants: ["containmentTolerance"]),
            RuleThreshold(
                key: "wallGap", unit: .meters, acceptable: 0...c.wallMountTolerance, constants: ["wallMountTolerance"]),
            RuleThreshold(key: "openingOverlap", unit: .meters, acceptable: 0...0),
        ]
    }

    public var constantsRead: [String] {
        ["containmentTolerance", "wallMountTolerance", "wallMountAngleTolerance"]
    }
}
