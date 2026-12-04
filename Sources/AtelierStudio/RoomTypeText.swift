import AtelierCore
import Foundation

/// A room's type in words for people: the sidebar's line under each room's name and the inspector's Type picker
/// (decision 287).
public enum RoomTypeText {
    /// "Living room", "Bedroom", "Home office", "Dining room", "Other", and "Not set" for `unspecified`.
    public static func name(_ roomType: RoomType) -> String {
        switch roomType {
        case .livingRoom: "Living room"
        case .bedroom: "Bedroom"
        case .homeOffice: "Home office"
        case .diningRoom: "Dining room"
        case .other: "Other"
        case .unspecified: "Not set"
        }
    }

    /// The types a person may choose, in the picker's order: the four the playbook knows, then other, then not set.
    public static let choices: [RoomType] = [.livingRoom, .bedroom, .homeOffice, .diningRoom, .other, .unspecified]
}
