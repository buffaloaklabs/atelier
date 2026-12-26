import AtelierCore
import Foundation

/// A seat's height read from its piece's model the first time something is stood on it (decision 1878).
extension EditSession {
    /// `apply(_:named:)`, in which a `stand` on a seat or bed that has no seat height yet is followed by a
    /// `setSeatHeight` of what `measure` reads for it, in the same step; what `measure` answers `nil` for keeps
    /// `Stacking.defaultSeatHeight(of:)`. `measure` is asked once for a seat, and for none with a height.
    public mutating func apply(
        _ operations: [EditOperation], named name: String, measuringSeats measure: (PlacedItem) -> Double?
    ) throws(EditSessionError) -> EditOutcome {
        var measured: Set<String> = []
        var heights: [EditOperation] = []
        for case .stand(_, let supportID?, _) in operations where measured.insert(supportID).inserted {
            guard let seat = layout.item(supportID), seat.seatHeight == nil, Stacking.seatKinds.contains(seat.kind),
                let height = measure(seat), height > 0, height <= seat.size.height
            else { continue }
            heights.append(.setSeatHeight(itemID: supportID, height: height))
        }
        guard !heights.isEmpty else { return try apply(operations, named: name) }
        return try apply(
            operations + heights, named: operations.count == 1 ? EditSession.stepName(operations[0]) : name)
    }
}
