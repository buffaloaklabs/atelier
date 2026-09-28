import Foundation

/// What the user asked for: the brief a designer model works from and an eval case checks against.
public struct DesignBrief: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The request in the user's words.
    public var text: String
    public var roomType: RoomType
    /// Zone purposes the design must cover.
    public var requiredZones: [ZonePurpose]
    /// Item kinds the design must contain.
    public var requiredKinds: [FurnitureKind]
    /// Items the user is keeping where they are: locked and placed by `user`.
    public var keptItems: [PlacedItem]

    public init(
        schemaVersion: Int = DesignBrief.currentSchemaVersion,
        text: String,
        roomType: RoomType,
        requiredZones: [ZonePurpose],
        requiredKinds: [FurnitureKind],
        keptItems: [PlacedItem]
    ) {
        self.schemaVersion = schemaVersion
        self.text = text
        self.roomType = roomType
        self.requiredZones = requiredZones
        self.requiredKinds = requiredKinds
        self.keptItems = keptItems
    }
}
