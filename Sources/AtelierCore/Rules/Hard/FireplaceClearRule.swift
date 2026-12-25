import Foundation

/// No floor item stands within 0.91 m in front of a fireplace's opening (its footprint's front). Rugs are exempt; a
/// hearth rug belongs there.
///
/// Validation reports a fireplace whose front faces a wall. When one reaches this rule anyway (an unvalidated room),
/// the opening is taken to be the side of the footprint that faces away from the nearest wall.
public struct FireplaceClearRule: DesignRule {
    public let id: RuleID = "fireplaceClear"
    public let name = "Fireplace clear"
    public let severity = Severity.hard
    public let rationale = "Sparks and heat need open floor in front of a fireplace."

    public init() {}

    /// The floor that must stay clear before `fireplace`: `clearance` deep in front of its opening, across its width,
    /// clipped to the room outline and to the fireplace's side of any partition across it. The opening is
    /// the footprint's front, or for a fireplace whose front faces a wall, the side `facing(_:in:)` picks.
    public static func clearArea(of fireplace: FixedFeature, in room: Room, clearance: Double) -> Polygon {
        let box = facing(fireplace.footprint, in: room)
        return room.outlinePolygon.clipped(to: box.zone(inFront: clearance).shape, reachedFrom: box.frontEdge)
    }

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let clearance = context.constants.fireplaceClearance
        let fireplaces = context.room.fixedFeatures.filter { $0.kind == .fireplace }
        guard !fireplaces.isEmpty else { return [notApplicable("No fireplace.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return fireplaces.compactMap { fireplace in
            guard let (zone, box) = context.prepared.fireplaceAreas[fireplace.id] else { return nil }
            let face = box.frontEdge
            let area = Overlay(.path(zone.vertices), kind: .clearance)
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, clear: Double)? in
                let shared = zone.clipped(to: item.footprint.shape)
                guard shared.area > 1e-9 else { return nil }
                return (item, shared.vertices.map { ($0 - face.a).dot(box.forward) }.min() ?? 0)
            }
            guard let nearest = hits.map(\.clear).min() else {
                return finding(
                    .pass, "The floor before \(fireplace.id) is clear.", featureIDs: [fireplace.id], overlays: [area])
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail,
                "\(names) is \(feetAndInches(nearest)) from \(fireplace.id); keep \(feetAndInches(clearance)) clear.",
                itemIDs: hits.map(\.item.id), featureIDs: [fireplace.id],
                measurements: [
                    RuleMeasurement(
                        key: "clearDepth", name: "distance from the fireplace", value: nearest, unit: .meters,
                        acceptable: clearance...Double.infinity)
                ],
                overlays: [area] + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }

    /// The footprint turned, if needed, so its front faces into the room: when the clear zone in front of it has no
    /// area inside the room, the quarter turn whose front best faces away from the nearest wall.
    static func facing(_ box: OrientedBox, in room: Room) -> OrientedBox {
        guard room.outlinePolygon.clipped(to: box.zone(inFront: 0.1).shape).area < 1e-6 else { return box }
        let shape = box.shape
        guard
            let wall = room.walls.min(by: {
                distance(from: shape, to: $0.segment) < distance(from: shape, to: $1.segment)
            })
        else { return box }
        let turns = [0.0, 90, 180, 270].map { turn -> OrientedBox in
            let quarter = turn == 90 || turn == 270
            return OrientedBox(
                center: box.center, width: quarter ? box.depth : box.width, depth: quarter ? box.width : box.depth,
                yawDegrees: Angle.normalized(box.yawDegrees + turn))
        }
        return turns.max { $0.forward.dot(wall.inwardNormal) < $1.forward.dot(wall.inwardNormal) } ?? box
    }
}

extension FireplaceClearRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearDepth", unit: .meters, acceptable: c.fireplaceClearance...Double.infinity,
                constants: ["fireplaceClearance"])
        ]
    }

    public var constantsRead: [String] {
        ["fireplaceClearance"]
    }
}
