import Foundation

/// Where a wall, opening or fixed feature came from. No rule, score or prompt reads it; it tells a person what still
/// needs confirming (`Room.annotationGaps`). `nil` on an element means unknown, as in a hand-authored room.
public enum ElementOrigin: String, Codable, Sendable, CaseIterable {
    /// The capture observed it: a wall fitted to observed planes or surfaces, an opening placed from an observed door,
    /// window or opening.
    case detected
    /// The extractor deduced it: a wall that closes the outline where nothing was observed, a door read from a surface
    /// standing out from a wall.
    case inferred
    /// A person entered or confirmed it.
    case annotated
}
