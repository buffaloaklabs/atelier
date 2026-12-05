import AtelierCore
import Foundation

/// One item naming a piece: the room and layout it stands in.
public struct PiecePlacement: Sendable, Equatable {
    public var roomSlug: String
    public var roomName: String
    public var variant: String
    public var itemID: String
    /// Whether `variant` is the room's active layout.
    public var isActive: Bool

    public init(roomSlug: String, roomName: String, variant: String, itemID: String, isActive: Bool) {
        self.roomSlug = roomSlug
        self.roomName = roomName
        self.variant = variant
        self.itemID = itemID
        self.isActive = isActive
    }
}
