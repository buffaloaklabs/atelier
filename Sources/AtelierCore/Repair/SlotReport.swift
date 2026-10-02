import Foundation

/// What would fit where an item repair could not move: the largest size of its kind that passes the hard rules where
/// it stands, and the free wall runs near it.
public struct SlotReport: Codable, Sendable, Equatable {
    public var itemID: String
    /// The largest size inside `FurnitureKind.typicalSize`, starting from the item's own size and shrinking the width,
    /// and for each width the depth, in 0.05 m steps, at which no hard rule fails for the item at its pose (width about
    /// its center, depth with its back kept where it is); `nil` when none does.
    public var largestFit: ItemSize?
    /// The free runs along the walls within 2 m of the item where an item of its depth and height can stand
    /// (`WallSlots.find`, with the other items as occupied).
    public var freeSlots: [WallSlot]

    public init(itemID: String, largestFit: ItemSize?, freeSlots: [WallSlot]) {
        self.itemID = itemID
        self.largestFit = largestFit
        self.freeSlots = freeSlots
    }

    /// How near a wall run must come to the item to be listed: 2 m (about 6′ 7″). Source: interpretation.
    public static let nearbyDistance = 2.0
}
