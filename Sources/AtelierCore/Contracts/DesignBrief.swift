import Foundation

/// What the user asked for: the brief a designer model works from and an eval case checks against.
///
/// Version 2 adds a required kind or kept item of a later kind (`FurnitureKind.laterKinds`, decisions 836 and 837). A
/// brief is made at the lowest version that holds it (`schemaVersion(requiredKinds:keptItems:)`, which `init` applies),
/// so a brief without one stays version 1.
public struct DesignBrief: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 2

    /// The lowest version that holds these kinds and kept items: 2 when any is of a later kind, else 1.
    public static func schemaVersion(requiredKinds: [FurnitureKind], keptItems: [PlacedItem]) -> Int {
        requiredKinds.contains { $0.isLaterKind } || keptItems.contains { $0.kind.isLaterKind } ? 2 : 1
    }

    /// Whether the brief names a later kind, which an older build cannot decode.
    public var holdsLaterKind: Bool {
        DesignBrief.schemaVersion(requiredKinds: requiredKinds, keptItems: keptItems) > 1
    }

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
    /// The design profile the design should follow (`DesignProfile.id`), when the user named one; `nil`, and left out
    /// of the JSON, otherwise.
    public var profileID: String?

    public init(
        schemaVersion: Int? = nil,
        text: String,
        roomType: RoomType,
        requiredZones: [ZonePurpose],
        requiredKinds: [FurnitureKind],
        keptItems: [PlacedItem],
        profileID: String? = nil
    ) {
        self.schemaVersion =
            schemaVersion ?? DesignBrief.schemaVersion(requiredKinds: requiredKinds, keptItems: keptItems)
        self.text = text
        self.roomType = roomType
        self.requiredZones = requiredZones
        self.requiredKinds = requiredKinds
        self.keptItems = keptItems
        self.profileID = profileID
    }
}
