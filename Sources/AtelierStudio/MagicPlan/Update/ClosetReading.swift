import AtelierCore

/// What the newer plan and the import records say of a room's closets (decision 1457).
struct ClosetReading: Sendable, Equatable {
    /// The found room's `adjoining`, in its own frame and by its own opening IDs.
    var proposals: [ClosetProposal]
    /// The uid of each found room of the plan; one two rooms hold is in `sharedUIDs` too.
    var uids: Set<String>
    var sharedUIDs: Set<String>
    /// Whether the found parent has a uid, without which no closet is called gone.
    var tellsGone: Bool
    /// MagicPlan's closet at the previous import, by uid, in the house room's frame.
    var previous: [String: Closet]
    /// The uids an earlier import offered this room.
    var offered: Set<String>
    /// The uids that are rooms of their own in the house, to the room's name.
    var ownRooms: [String: String]

    /// Nothing known: every closet stays as it is, or goes with its door.
    static let none = ClosetReading(
        proposals: [], uids: [], sharedUIDs: [], tellsGone: false, previous: [:], offered: [], ownRooms: [:])
}

/// Closet ID → variant → the IDs of the items standing in it, sorted.
typealias ClosetContents = [String: [String: [String]]]
