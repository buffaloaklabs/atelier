import Foundation

/// How large a card or spinner standing at a piece is drawn (decision 2118): at arm's length as it is, and farther away
/// larger in step, as the system's windows are, so that it reads and can be pinched from across the room.
public enum CardSize {
    /// Up to this far, in meters, it is drawn as it is.
    public static let near = 0.9
    public static let largest = 5.0
    /// A smaller change than this, as a share, is passed over, so it does not swell with every sway of the head.
    public static let step = 0.08

    /// The scale at `distance` meters, given the scale it has `now`.
    public static func scale(distance: Double, now: Double) -> Double {
        let wanted = min(max(distance / near, 1), largest)
        return abs(wanted - now) < now * step ? now : wanted
    }
}
