import Foundation

/// The readings of how a layout's seats and their groups are arranged.
///
/// - `symmetry`: the main group is the conversation or media zone with a focal point holding the most floor items
///   (floor-mounted, rugs aside) other than its focal item; the first in the layout's zone order on a tie, so a zone
///   holding only its focal item never wins over one with a piece to mirror. Its axis passes through the focal
///   point's position, read as `RuleContext.focalPosition(of:)` reads it, along the focal item's facing, a feature's
///   front normal, or the inward normal of an opening's or a wall point's wall. Each of the group's floor items other
///   than the focal item is mirrored across the axis; its mismatch is the least, over those same items including
///   itself, of the distance from its mirror image to that item's center plus the differences in width and depth, over
///   `symmetryReach`, capped at 1. Yaw is not read: a piece and its partner match by position and size, whichever way
///   each is turned. The reading is 1 − the mean mismatch; `nil` without a main group, or when it holds
///   no floor item but its focal item.
/// - `seatingGroups`: lounge seats (floor-mounted seating other than desk and dining chairs) are joined when their
///   centers lie within `conversationDistanceAcceptable.upperBound` of each other, transitively; the number of groups,
///   0 with no lounge seat.
/// - `seatsServed`: the share of lounge seats with a coffee, side or console table or a nightstand whose footprint is
///   within `seatTableReach` of the seat's, and a floor or table lamp within `lampReach`, footprint to footprint, as
///   `lightingLayers` measures it; `nil` with no lounge seat.
enum GroupTendencies {
    static func measure(_ input: TendencyInput) -> [(TendencyMeasure, Double?)] {
        [
            (.symmetry, symmetry(input)),
            (.seatingGroups, Double(seatingGroups(input))),
            (.seatsServed, seatsServed(input)),
        ]
    }

    static func symmetry(_ input: TendencyInput) -> Double? {
        guard let mismatches = mismatches(input), !mismatches.isEmpty else { return nil }
        return 1 - mismatches.map(\.mismatch).reduce(0, +) / Double(mismatches.count)
    }

    /// Each floor item of the main group but its focal item, in order of their IDs, with its mismatch as `symmetry`
    /// reads it; `nil` without a main group.
    static func mismatches(_ input: TendencyInput) -> [(id: String, mismatch: Double)]? {
        let room = input.room.room
        var best: (zone: Zone, origin: Vec2, axis: Vec2, members: [PlacedItem])?
        for zone in input.layout.zones where zone.purpose == .conversation || zone.purpose == .media {
            guard let focal = zone.focalPoint,
                let origin = focalPosition(of: focal, layout: input.layout, room: room),
                let axis = axis(of: focal, layout: input.layout, room: room), axis.length > 1e-9
            else { continue }
            let focalID: String? =
                if case .item(let id) = focal { id } else { nil }
            // `floorItems` is in order of IDs already; sorting again keeps that order whatever builds the input.
            let members = input.floorItems.filter { $0.zoneID == zone.id && $0.id != focalID }.sorted { $0.id < $1.id }
            if members.count > (best?.members.count ?? -1) { best = (zone, origin, axis.normalized, members) }
        }
        guard let group = best else { return nil }

        let reach = input.constants.symmetryReach
        return group.members.map { item -> (id: String, mismatch: Double) in
            let offset = item.position - group.origin
            let mirror = group.origin + group.axis * (2 * offset.dot(group.axis)) - offset
            let nearest =
                group.members.map { other in
                    mirror.distance(to: other.position) + abs(item.size.width - other.size.width)
                        + abs(item.size.depth - other.size.depth)
                }.min() ?? .infinity
            return (item.id, reach > 1e-12 ? min(nearest / reach, 1) : (nearest > 1e-9 ? 1 : 0))
        }
    }

    /// The direction of a focal point's axis: an item's facing, a feature's front normal, or the inward normal of the
    /// wall an opening or a wall point is on.
    static func axis(of focal: FocalPoint, layout: Layout, room: Room) -> Vec2? {
        switch focal {
        case .item(let id): layout.item(id)?.footprint.forward
        case .feature(let id): room.fixedFeature(id)?.footprint.forward
        case .opening(let id): room.opening(id).flatMap { room.wall($0.wallID) }?.inwardNormal
        case .wallPoint(let wallID, _): room.wall(wallID)?.inwardNormal
        }
    }

    static func seatingGroups(_ input: TendencyInput) -> Int {
        let seats = input.loungeSeats
        let reach = input.constants.conversationDistanceAcceptable.upperBound
        var parent = Array(seats.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index { index = parent[index] }
            return index
        }
        for a in seats.indices {
            for b in seats.indices where b > a && seats[a].position.distance(to: seats[b].position) <= reach + 1e-9 {
                parent[root(b)] = root(a)
            }
        }
        return Set(seats.indices.map(root)).count
    }

    static func seatsServed(_ input: TendencyInput) -> Double? {
        let constants = input.constants
        let tableKinds: Set<FurnitureKind> = [.coffeeTable, .sideTable, .consoleTable, .nightstand]
        let tables = input.items.filter { tableKinds.contains($0.kind) }.map(\.footprint.shape)
        let lamps = input.items.filter { $0.kind == .floorLamp || $0.kind == .tableLamp }.map(\.footprint.shape)
        let served = input.loungeSeats.filter { seat in
            let shape = seat.footprint.shape
            return tables.contains { $0.distance(to: shape) <= constants.seatTableReach }
                && lamps.contains { $0.distance(to: shape) <= constants.lampReach }
        }
        return TendencyInput.share(served.count, of: input.loungeSeats.count)
    }
}
