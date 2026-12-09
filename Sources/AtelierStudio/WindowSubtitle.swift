import AtelierCore
import Foundation

/// The window's subtitle under the room's name (decision 413): the house's name and the room's outline's bounding
/// box, width along x by depth along z, in feet and inches: "Fixture House · 14′ 0″ × 16′ 0″".
public enum WindowSubtitle {
    public static func text(house: String, room: Room) -> String {
        let xs = room.outline.map(\.x)
        let zs = room.outline.map(\.z)
        guard let minX = xs.min(), let maxX = xs.max(), let minZ = zs.min(), let maxZ = zs.max() else { return house }
        return "\(house) · \(Length.feetAndInches(maxX - minX)) × \(Length.feetAndInches(maxZ - minZ))"
    }
}
