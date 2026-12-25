import AtelierCore
import Foundation

/// Where a built-in stands: in the room, or in one of its closets (decision 1814). The built-in sheet and the inspector's
/// rows read a closet as a small room, so what they say of a wall, a door or a run is the closet's.
extension Room {
    /// The room itself for `nil`, else the closet as a room of its own in the same frame (`Closet.asRoom(in:)`); `nil`
    /// when the room lacks the closet or one of its doors has no place on it.
    public func space(inCloset closetID: String?) -> Room? {
        guard let closetID else { return self }
        return closet(closetID)?.asRoom(in: self)
    }

    /// The closets a built-in can be put into.
    public var closetsForBuiltIns: [Closet] {
        (closets ?? []).filter { $0.asRoom(in: self) != nil }
    }

    /// The one place `featureIDs` all stand in: the closet's ID, or an inner `nil` for the room. `nil` when they stand in
    /// several.
    func sharedCloset(of featureIDs: [String]) -> String?? {
        let places = Set(featureIDs.map { closet(holding: $0)?.id })
        return places.count == 1 ? places.first : nil
    }
}
