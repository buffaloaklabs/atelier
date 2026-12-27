import AtelierCore
import Foundation

/// What is stood on a seat takes the seat's height and stands clear of its back, both read from the seat's model when it
/// has one (decisions 1878, 1880 and 1883).
extension EditSession {
    /// `apply(_:named:)`, in which what a `stand` puts on a seat or bed stands clear of its back, and a seat that has no
    /// height yet is given the height `measure` reads, by a `setSeatHeight` in the same step. Where `measure` answers
    /// `nil`, `Stacking.defaultSeatHeight(of:)` and `defaultBackDepth(of:)` hold. It is asked once for a seat. A `move`
    /// of what stands on a seat already, to a place still over it, stands clear of the back too, unless `operations`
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
                !moved.contains(supportID), let seat = layout.item(supportID), Stacking.seatKinds.contains(seat.kind),
                seat.footprint.shape.contains(position), let rider = layout.item(itemID)
            {
                let found = seats[supportID] ?? measure(seat)
                seats[supportID] = .some(found)
                let depth = found?.backDepth ?? Stacking.defaultBackDepth(of: seat)
                let clear = Stacking.clearOfBack(rider, at: position, on: seat, backDepth: depth)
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
            let landing = Stacking.landing(at: position ?? rider.position, on: seat.footprint)
            let clear = Stacking.clearOfBack(
                rider, at: landing, on: seat, backDepth: found?.backDepth ?? Stacking.defaultBackDepth(of: seat))
            edited.append(
                .stand(itemID: itemID, on: supportID, position: clear == landing ? position : clear))
            if isFirst, seat.seatHeight == nil, let height = found?.height, height > 0, height <= seat.size.height {
                heights.append(.setSeatHeight(itemID: supportID, height: height))
            }
        }
        guard !heights.isEmpty else { return try apply(edited, named: name) }
        return try apply(edited + heights, named: edited.count == 1 ? EditSession.stepName(edited[0]) : name)
    }
}
