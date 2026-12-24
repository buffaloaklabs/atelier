import AtelierCore
import Foundation

/// What VoiceOver says of a room's plan and its 3D view, neither of which it can read (decision 1513).
extension OpenRoom {
    /// The room's size and how much stands in it: "12 feet by 15 feet 6 inches, 9 pieces of furniture". The size is the
    /// outline's from end to end each way.
    public var spokenSummary: String {
        let box = room.outlinePolygon.boundingBox
        let size = "\(Self.spoken(box.max.x - box.min.x)) by \(Self.spoken(box.max.z - box.min.z))"
        let furniture =
            switch layout.items.count {
            case 0: "no furniture"
            case 1: "1 piece of furniture"
            case let count: "\(count) pieces of furniture"
            }
        return "\(size), \(furniture)"
    }

    /// `meters` to the nearest inch in words, since the signs for feet and inches are read as "prime".
    static func spoken(_ meters: Double) -> String {
        let inches = Int((meters / Length.metersPerInch).rounded())
        let parts = [(inches / 12, "foot", "feet"), (inches % 12, "inch", "inches")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.isEmpty ? "0 inches" : parts.joined(separator: " ")
    }
}
