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
/// - `focalAxisOffset`: the same main group and axis (`mainGroup`). Its pieces are the group's lounge seats, coffee
///   tables and ottomans other than the focal item; side tables, lamps, plants and rugs are left out, so a lamp on one
///   side does not move the group's center. The reading is the distance, in meters, from the axis to the pieces'
///   center weighted by footprint area (width × depth), as `balance` weights its furniture center: |Σ Aᵢ (cᵢ − o) · n̂|
///   / Σ Aᵢ, with o the focal point's position and n̂ the axis's perpendicular. A mirrored pair cancels, and a sofa
///   counts for more than a stool. `nil` without a main group, or when the group holds no lounge seat.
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
            (.focalAxisOffset, focalAxisOffset(input)),
            (.seatingGroups, Double(seatingGroups(input))),
            (.seatsServed, seatsServed(input)),
        ]
    }

    static func symmetry(_ input: TendencyInput) -> Double? {
        guard let mismatches = mismatches(input), !mismatches.isEmpty else { return nil }
        return 1 - mismatches.map(\.mismatch).reduce(0, +) / Double(mismatches.count)
    }

    /// The group `symmetry` and `focalAxisOffset` read: the conversation or media zone with a focal point whose
    /// position and axis are known (`FocalAxis.of`), holding the most floor items other than its focal item, the first
    /// in zone order on a tie. `axis` is its `FocalAxis`, `zoneID` the zone's ID, `focalID` its focal item's ID when
    /// the focal point is an item, and `members` the zone's floor items but the focal item, in order of their IDs;
    /// `nil` with no such zone. The search under a profile that seeks an axis reads the same group (`HillClimb`).
    static func mainGroup(_ input: TendencyInput) -> MainGroup? {
        let room = input.room.room
        var best: MainGroup?
        for zone in input.layout.zones where zone.purpose == .conversation || zone.purpose == .media {
            guard let focal = zone.focalPoint, let axis = FocalAxis.of(focal, layout: input.layout, room: room)
            else { continue }
            let focalID: String? =
                if case .item(let id) = focal { id } else { nil }
            // `floorItems` is in order of IDs already; sorting again keeps that order whatever builds the input.
            let members = input.floorItems.filter { $0.zoneID == zone.id && $0.id != focalID }.sorted { $0.id < $1.id }
            if members.count > (best?.members.count ?? -1) {
                best = MainGroup(axis: axis, zoneID: zone.id, focalID: focalID, members: members)
            }
        }
        return best
    }

    /// What `mainGroup` returns.
    struct MainGroup {
        var axis: FocalAxis
        var zoneID: String
        var focalID: String?
        var members: [PlacedItem]
    }

    /// Each floor item of the main group but its focal item, in order of their IDs, with its mismatch as `symmetry`
    /// reads it; `nil` without a main group.
    static func mismatches(_ input: TendencyInput) -> [(id: String, mismatch: Double)]? {
        guard let group = mainGroup(input) else { return nil }

        let reach = input.constants.symmetryReach
        return group.members.map { item -> (id: String, mismatch: Double) in
            let mirror = group.axis.mirror(item.position)
            let nearest =
                group.members.map { other in
                    mirror.distance(to: other.position) + abs(item.size.width - other.size.width)
                        + abs(item.size.depth - other.size.depth)
                }.min() ?? .infinity
            return (item.id, reach > 1e-12 ? min(nearest / reach, 1) : (nearest > 1e-9 ? 1 : 0))
        }
    }

    static func focalAxisOffset(_ input: TendencyInput) -> Double? {
        guard let group = mainGroup(input) else { return nil }
        let pieces = group.members.filter(FocalAxis.isGroupPiece)
        guard pieces.contains(where: \.kind.isLoungeSeat) else { return nil }
        return group.axis.signedOffset(of: pieces).map(abs)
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
