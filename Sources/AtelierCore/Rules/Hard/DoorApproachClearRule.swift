import Foundation

/// No floor item stands in the area 0.76 m deep in front of a door, passage or closet door, across its width. Only the
/// part of that area inside the room counts, so a door by a corner whose neighboring wall leans in over the approach
/// is judged on the floor that exists.
///
/// A closet built into the room as a fixed feature (kind `closet`) has its doors on its front face, so that face is a
/// closet door here: the area 0.76 m deep in front of it, across its width, stays clear too.
public struct DoorApproachClearRule: DesignRule {
    public let id: RuleID = "doorApproachClear"
    public let name = "Door approach clear"
    public let severity = Severity.hard
    public let rationale = "A person needs room to step through a doorway and to stand while opening a door or closet."

    public init() {}

    /// A doorway or closet front to keep clear: the approach area, and the line and direction its depth is measured
    /// from.
    private struct Approach {
        var openingID: String?
        var featureID: String?
        var zone: ConvexShape
        var start: Vec2
        var inward: Vec2

        var id: String { openingID ?? featureID ?? "" }
    }

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let depth = context.constants.doorApproachDepth
        let room = context.room
        let doorways = room.openings.filter { $0.kind != .window }.compactMap { opening -> Approach? in
            guard let zone = opening.approachZone(in: room, depth: depth), let span = opening.segment(in: room),
                let inward = opening.inwardNormal(in: room)
            else { return nil }
            return Approach(openingID: opening.id, featureID: nil, zone: zone, start: span.a, inward: inward)
        }
        let closets = room.fixedFeatures.filter { $0.kind == .closet }.map { closet in
            Approach(
                openingID: nil, featureID: closet.id, zone: closet.footprint.zone(inFront: depth).shape,
                start: closet.footprint.frontEdge.a, inward: closet.footprint.forward)
        }
        let approaches = doorways + closets
        guard !approaches.isEmpty else { return [notApplicable("No doors, passages or closets.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return approaches.map { approach in
            let area = context.clippedToRoom(approach.zone)
            let clearance = Overlay(.path(area.vertices), kind: .clearance)
            let openingIDs = approach.openingID.map { [$0] } ?? []
            let featureIDs = approach.featureID.map { [$0] } ?? []
            // For each item in the approach, how far from the doorway it starts.
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, clear: Double)? in
                let shared = area.clipped(to: item.footprint.shape)
                guard shared.area > 1e-9 else { return nil }
                return (item, shared.vertices.map { ($0 - approach.start).dot(approach.inward) }.min() ?? 0)
            }
            guard let nearest = hits.map(\.clear).min() else {
                return finding(
                    .pass, "The approach to \(approach.id) is clear.", openingIDs: openingIDs, featureIDs: featureIDs,
                    overlays: [clearance])
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail,
                "\(names) stands \(feetAndInches(nearest)) in front of \(approach.id); keep \(feetAndInches(depth)) clear.",
                itemIDs: hits.map(\.item.id), openingIDs: openingIDs, featureIDs: featureIDs,
                measurements: [
                    RuleMeasurement(
                        name: "clear depth in front of \(approach.id)", value: nearest, unit: .meters,
                        acceptable: depth...Double.infinity)
                ],
                overlays: [clearance] + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }
}
