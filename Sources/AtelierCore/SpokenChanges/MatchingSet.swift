import Foundation

extension Layout {
    /// The items that change with `itemID` (decision 2111): those of its kind that are the same piece, or, with none
    /// chosen, the same size, none locked, as six like dining chairs are; in layout order. At most `limit`, else the
    /// item alone. The headset and the Mac read it from one place, so both mute the same pieces.
    public func matchingSet(of itemID: String, limit: Int = ChangeRequest.maximumItems) -> [String] {
        guard let item = item(itemID) else { return [] }
        let same = items.filter {
            $0.id == itemID
                || $0.kind == item.kind && $0.pieceID == item.pieceID && $0.size == item.size && !$0.locked
        }
        return same.count <= limit ? same.map(\.id) : [itemID]
    }
}
