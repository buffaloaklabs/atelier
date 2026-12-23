import AtelierCore
import Foundation

/// A door's hinge and swing in words, as seen from inside the room facing the door (decision 362).
///
/// A validated room's walls run counterclockwise as seen from above, so standing inside facing a wall, its start is on
/// the right hand: `nearStart` is "hinge on the right" for every wall.
public enum DoorText {
    public enum Hand: Sendable, Equatable { case left, right }

    /// The label of a length measured along a wall from its start, and the note that says where one stands to read it
    /// (decision 1456).
    public static let fromWallStart = "From the wall's right end"
    /// The same after what is measured: "Offset from the wall's right end".
    public static func fromWallStart(_ what: String) -> String { "\(what) f\(fromWallStart.dropFirst())" }
    public static let wallSide = "Seen from inside the room, facing the wall."

    /// The hinge end as seen from inside the room facing the door.
    public static func hand(of hinge: DoorSwing.Hinge) -> Hand {
        hinge == .nearStart ? .right : .left
    }

    public static func hinge(for hand: Hand) -> DoorSwing.Hinge {
        hand == .right ? .nearStart : .nearEnd
    }

    /// "Hinged, hinge on the right, opens into the room"; "Pocket door"; "Closet door, sliding"; "Pair of hinged doors,
    /// open into the room"; "Closet, pair of bifold doors" (decision 860); "Window"; "Passage, no door" (decision 862);
    /// a passage set above the floor, "Pass-through, above the floor" (decision 631).
    public static func describe(_ opening: Opening) -> String {
        switch opening.kind {
        case .window: return "Window"
        case .passage: return opening.isWayIn() ? "Passage, no door" : "Pass-through, above the floor"
        case .door:
            guard let swing = opening.swing else { return "Door, how it moves not yet given" }
            return describe(swing)
        case .closetDoor:
            guard let swing = opening.swing else { return "Closet door, how it moves not yet given" }
            if swing.isPair { return "Closet, " + lowercasedFirst(describe(swing)) }
            switch swing.style {
            case .hinged:
                return "Closet door, " + lowercasedFirst(describe(swing))
            case .bifold where swing.direction == .outward: return "Closet door, bifold, folds out of the room"
            default: return "Closet door, \(swing.style.rawValue)"
            }
        }
    }

    /// A swing in words: "Hinged, hinge on the right, opens into the room", "Sliding door", "Bifold door, folds out of
    /// the room"; a pair, "Pair of hinged doors, open into the room", "Pair of bifold doors" (decision 860).
    public static func describe(_ swing: DoorSwing) -> String {
        if swing.isPair {
            var words = "Pair of \(swing.style.rawValue) doors"
            switch (swing.style, swing.direction) {
            case (.hinged, .inward?): words += ", open into the room"
            case (.hinged, .outward?): words += ", open out of the room"
            case (.bifold, .outward?): words += ", fold out of the room"
            default: break
            }
            return words
        }
        switch swing.style {
        case .hinged:
            var parts = ["Hinged"]
            if let hinge = swing.hinge {
                parts.append("hinge on the \(hand(of: hinge) == .right ? "right" : "left")")
            }
            if let direction = swing.direction {
                parts.append(direction == .inward ? "opens into the room" : "opens out of the room")
            }
            return parts.joined(separator: ", ")
        case .sliding: return "Sliding door"
        case .pocket: return "Pocket door"
        case .bifold: return swing.direction == .outward ? "Bifold door, folds out of the room" : "Bifold door"
        }
    }

    private static func lowercasedFirst(_ words: String) -> String {
        words.prefix(1).lowercased() + words.dropFirst()
    }
}
