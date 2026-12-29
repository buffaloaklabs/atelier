import AtelierCore
import Foundation

/// What is stood on a seat takes the seat's height and stands clear of its back, its arms and what is there already, the
/// seat read from its model when it has one (decisions 1878, 1880, 1883 and 1920 to 1922).
extension EditSession {
    /// `apply(_:named:)`, in which what a `stand` puts on a seat or bed stands clear of its back and arms, and a seat that
    /// has no height yet is given the height `measure` reads, by a `setSeatHeight` in the same step. A `stand` that names
    /// no position, as a menu's does, is also put clear of what stands on the seat already. Where `measure` answers
    /// `nil`, the seat is the one drawn (`SeatPlacement.drawnSeat(of:)`). It is asked once for a seat. A `move` of what
    /// stands on a seat already, to a place still over it, stands clear of the back and arms too, unless `operations`
    /// move the seat as well.
    public mutating func apply(
        _ operations: [EditOperation], named name: String, measuringSeats measure: (PlacedItem) -> SeatFinder.Seat?
    ) throws(EditSessionError) -> EditOutcome {
        var seats: [String: SeatFinder.Seat?] = [:]
        var placed: [String: PlacedItem] = [:]
        var edited: [EditOperation] = []
        var heights: [EditOperation] = []
        let tolerance = room.constants.restingTolerance
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        let moved = Set(
            operations.compactMap { operation -> String? in
                if case .move(let itemID, _) = operation { itemID } else { nil }
            })
        for operation in operations {
            if case .move(let itemID, let position) = operation, let supportID = supports[itemID],
                !moved.contains(supportID), let seat = layout.item(supportID), let rider = layout.item(itemID),
                SeatPlacement.isOnSeat(rider, of: seat), seat.footprint.shape.contains(position)
            {
                let found = seats[supportID] ?? measure(seat)
                seats[supportID] = .some(found)
                let clear = SeatPlacement.clear(
                    rider, at: position, on: seat, found: found ?? SeatPlacement.drawnSeat(of: seat))
                edited.append(.move(itemID: itemID, position: clear))
                continue
            }
            if case .place(let item) = operation { placed[item.id] = item }
            guard case .stand(let itemID, let supportID?, let position) = operation,
                let seat = layout.item(supportID), Stacking.seatKinds.contains(seat.kind),
                let rider = placed[itemID] ?? layout.item(itemID)
            else {
                edited.append(operation)
                continue
            }
            let isFirst = seats[supportID] == nil
            let found = seats[supportID] ?? measure(seat)
            seats[supportID] = .some(found)
            let open = found ?? SeatPlacement.drawnSeat(of: seat)
            let landing = Stacking.landing(at: position ?? rider.position, on: seat.footprint)
            var clear = SeatPlacement.clear(rider, at: landing, on: seat, found: open)
            if position == nil {
                // Only what a person placed is at the seat's height, or comes down to it with this step (decision 1872).
                let others = layout.items.filter {
                    supports[$0.id] == supportID && $0.id != itemID && $0.placedBy == .user
                }
                clear = SeatPlacement.clear(rider, at: clear, of: others.map(\.footprint), on: seat, found: open)
            }
            edited.append(
                .stand(itemID: itemID, on: supportID, position: clear == landing ? position : clear))
            if isFirst, seat.seatHeight == nil, let height = found?.height, height > 0, height <= seat.size.height {
                heights.append(.setSeatHeight(itemID: supportID, height: height))
            }
        }
        guard !heights.isEmpty else { return try apply(edited, named: name) }
        return try apply(edited + heights, named: edited.count == 1 ? EditSession.stepName(edited[0]) : name)
    }

    /// The edits that nudge `itemIDs` by `offset`, `GroupMove.operations`' for each, in which what stands on a seat stops
    /// at the seat's back and arms, read as `apply(_:named:measuringSeats:)` reads them, and so leaves the seat only over
    /// an open edge (decision 1921). An item that does not move is left out.
    public func nudging(
        _ itemIDs: [String], by offset: Vec2, measuringSeats measure: (PlacedItem) -> SeatFinder.Seat?
    ) -> [EditOperation] {
        let tolerance = room.constants.restingTolerance
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        var seats: [String: SeatFinder.Seat] = [:]
        return itemIDs.flatMap { id -> [EditOperation] in
            var offset = offset
            if let rider = layout.item(id), let seat = supports[id].flatMap({ layout.item($0) }),
                SeatPlacement.isOnSeat(rider, of: seat)
            {
                let found = seats[seat.id] ?? measure(seat) ?? SeatPlacement.drawnSeat(of: seat)
                seats[seat.id] = found
                offset =
                    SeatPlacement.stopping(rider, from: rider.position, by: offset, on: seat, found: found)
                    - rider.position
                guard offset != .zero else { return [] }
            }
            return GroupMove.operations(
                moving: [id], by: offset, in: layout, room: room.room, tolerance: tolerance)
        }
    }
}
