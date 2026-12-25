import Foundation

/// No floor item stands in the area 0.76 m deep in front of a door, passage or closet door, across its width. Only the
/// part of that area inside the room counts, so a door by a corner whose neighboring wall leans in over the approach
/// is judged on the floor that exists. An opening set above `walkableSillMaximum`, a pass-through, is not walked
/// through and is not judged (decision 631).
public struct DoorApproachClearRule: DesignRule {
    public let id: RuleID = "doorApproachClear"
    public let name = "Door approach clear"
    public let severity = Severity.hard
    public let rationale = "A person needs room to step through a doorway and to stand while opening a door or closet."

    public init() {}

    /// The floor that must stay clear in front of `opening`: the area `depth` deep inside the room across its width,
    /// clipped to the room outline and to the opening's side of any partition across it. `nil` when the opening names no
    /// wall of `room`.
    public static func approachArea(of opening: Opening, in room: Room, depth: Double) -> Polygon? {
        opening.approachFloor(in: room, depth: depth)
    }

    public func evaluate(_ context: RuleContext) -> [RuleFinding] {
        let depth = context.constants.doorApproachDepth
        let openings = context.room.openings.filter {
            $0.isWalkable(maximumSill: context.constants.walkableSillMaximum)
        }
        guard !openings.isEmpty else { return [notApplicable("No doors or passages.")] }
        guard !context.floorItems.isEmpty else { return [notApplicable("No item occupies the floor.")] }
        return openings.compactMap { opening in
            guard let approach = context.prepared.approachAreas[opening.id],
                let span = opening.segment(in: context.room), let inward = opening.inwardNormal(in: context.room)
            else { return nil }
            let clearance = Overlay(.path(approach.vertices), kind: .clearance)
            // For each item in the approach, how far from the opening it starts.
            let hits = context.floorItems.compactMap { item -> (item: PlacedItem, clear: Double)? in
                let shared = approach.clipped(to: item.footprint.shape)
                guard shared.area > 1e-9 else { return nil }
                return (item, shared.vertices.map { ($0 - span.a).dot(inward) }.min() ?? 0)
            }
            guard let nearest = hits.map(\.clear).min() else {
                return finding(
                    .pass, "The approach to \(opening.id) is clear.", openingIDs: [opening.id], overlays: [clearance])
            }
            let names = hits.map(\.item.name).joined(separator: ", ")
            return finding(
                .fail,
                "\(names) stands \(feetAndInches(nearest)) in front of \(opening.id); keep \(feetAndInches(depth)) clear.",
                itemIDs: hits.map(\.item.id), openingIDs: [opening.id],
                measurements: [
                    RuleMeasurement(
                        key: "clearDepth", name: "clear depth in front of \(opening.id)", value: nearest, unit: .meters,
                        acceptable: depth...Double.infinity)
                ],
                overlays: [clearance] + hits.map { Overlay(.shape($0.item.footprint.shape), kind: .violation) })
        }
    }
}

extension DoorApproachClearRule {
    public func thresholds(_ c: RuleConstants) -> [RuleThreshold] {
        [
            RuleThreshold(
                key: "clearDepth", unit: .meters, acceptable: c.doorApproachDepth...Double.infinity,
                constants: ["doorApproachDepth"])
        ]
    }

    public var constantsRead: [String] {
        ["doorApproachDepth"] + ContextConstants.entries
    }
}
