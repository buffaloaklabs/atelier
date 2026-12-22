import AtelierCore
import Foundation

/// The placement guide's words on the headset (decision 1302), the only place it turns meters into feet and inches.
///
/// The sentences for a part of what is left to do are nil under `PlacementConstants.wordSlide` or `wordDegrees`, and
/// for a part that is not finite.
public enum PlacementText {
    // MARK: What is left to do

    /// Whole inches under 36″, else feet and inches; rounded to the inch first.
    public static func length(_ meters: Double) -> String {
        // `Length` words what is not finite or is past a kilometer.
        guard meters.isFinite, abs(meters) <= 1000 else { return Length.feetAndInches(meters) }
        let inches = Int((abs(meters) / Length.metersPerInch).rounded())
        return inches < 36 ? "\(inches)″" : "\(inches / 12)′ \(inches % 12)″"
    }

    /// "Slide 8″ left and 3″ toward you." `right` and `away` are as the owner faces, as
    /// `PlacementError.components(facing:)` gives them.
    public static func slide(right: Double, away: Double) -> String? {
        var parts: [String] = []
        if isSaid(right) { parts.append("\(length(right)) \(right > 0 ? "right" : "left")") }
        if isSaid(away) { parts.append("\(length(away)) \(away > 0 ? "away" : "toward you")") }
        return parts.isEmpty ? nil : "Slide \(parts.joined(separator: " and "))."
    }

    /// The slide when nobody knows which way the owner faces.
    public static func slide(distance: Double) -> String? {
        isSaid(distance) ? "Slide \(length(distance))." : nil
    }

    /// A wall piece's slide, `right` as seen facing the wall.
    public static func wallSlide(right: Double) -> String? {
        slide(right: right, away: 0)
    }

    public static func rise(_ meters: Double) -> String? {
        isSaid(meters) ? "\(meters > 0 ? "Raise" : "Lower") \(length(meters))." : nil
    }

    public static func turn(_ degrees: Double) -> String? {
        rotation("Turn", degrees)
    }

    public static func tilt(_ degrees: Double) -> String? {
        rotation("Tilt", degrees)
    }

    /// For a reading that no sentence above fits, such as a frame pinched bottom-right first, whose tilt is not said.
    public static let measureAgain = "Measure it again."

    /// For a wall piece whose reading was taken on another wall than the one it now hangs on.
    public static let measureOnNewWall = "Measure it again on its new wall."

    /// Whether a length is long enough to say or draw.
    static func isSaid(_ meters: Double) -> Bool {
        meters.isFinite && abs(meters) >= PlacementConstants.wordSlide - 1e-9
    }

    /// Whether a turn or tilt is large enough to say or draw.
    static func isSaid(degrees: Double) -> Bool {
        degrees.isFinite && abs(degrees) >= PlacementConstants.wordDegrees - 1e-9
    }

    private static func rotation(_ verb: String, _ degrees: Double) -> String? {
        guard isSaid(degrees: degrees) else { return nil }
        let whole = Int(abs(degrees).rounded())
        return "\(verb) \(whole)° \(degrees > 0 ? "counterclockwise" : "clockwise")."
    }

    // MARK: Placed

    /// "Placed. Within 1″ and 1°." Each number is the error rounded up, at least 1; a wall piece's inches are the
    /// larger of its slide and its rise. A part the error does not hold is left out.
    public static func placed(error: PlacementError, class placementClass: PlacementClass) -> String {
        var distance = error.distance
        if placementClass == .wall { distance = max(distance, abs(error.rise ?? 0)) }
        let inches = "Placed. Within \(atLeastOne(distance / Length.metersPerInch))″"
        switch placementClass {
        case .wall:
            guard let tilt = error.tiltDegrees else { break }
            return "\(inches), and level within \(atLeastOne(tilt))°."
        case .floor, .surface:
            guard let turn = error.turnDegrees else { break }
            return "\(inches) and \(atLeastOne(turn))°."
        case .ceiling: break
        }
        return "\(inches)."
    }

    public static let aboutLevel = "About level — check with a level."

    /// Rounded up, forgiving what floating point leaves on the end of a whole number.
    private static func atLeastOne(_ value: Double) -> Int {
        guard value.isFinite, abs(value) < 1e6 else { return 1 }
        return max(1, Int((abs(value) - 1e-6).rounded(.up)))
    }

    // MARK: Measuring

    /// What to pinch next, `count` pinches already taken. The marks stand on the ghost, so the words name the real piece:
    /// the ghost's own corners, pinched, would read as placed.
    public static func prompt(method: TouchMethod, count: Int) -> String {
        let isFirst = count == 0
        switch method {
        case .twoCorners: return "Pinch corner \(isFirst ? 1 : 2) on the real piece."
        case .across:
            return isFirst
                ? "Pinch one side of the real piece at its widest." : "Pinch the other side of the real piece."
        case .base: return "Pinch the middle of the real piece at its base, at its pole or stem."
        case .plumb: return "Pinch the floor straight under the fixture, or under its box."
        case .diagonal:
            return isFirst ? "Pinch the real piece's top-left corner." : "Pinch its bottom-right corner."
        }
    }

    /// `difference` is `TouchGeometry.lengthDifference`: positive when the pinches are too far apart.
    public static func mismatch(_ difference: Double) -> String {
        "Your pinches are \(length(difference)) \(difference > 0 ? "farther apart" : "closer together") than the "
            + "piece. Check that you pinched the real piece's corners that match the marks."
    }

    /// A wall piece's corners are asked for by name, the others' by number.
    public static func orderInDoubt(_ placementClass: PlacementClass) -> String {
        let order =
            placementClass == .wall
            ? "Pinch the top-left corner first, then the bottom-right."
            : "Pinch corner 1 on the real piece first, then corner 2."
        return "The corners may be the wrong way round. \(order)"
    }

    public static func touchError(_ error: TouchError) -> String {
        switch error {
        case .offTheWall: "That pinch was off the wall. Pinch the piece's corners."
        case .noWall:
            "Drawing Room cannot tell which wall this piece hangs on. Place it by eye and choose "
                + "Place Here Anyway."
        case .pointsTooClose: "Those pinches were too close together. Try again."
        case .notFinite, .wrongCount: "That pinch could not be read. Try again."
        }
    }

    // MARK: The reading's source

    /// Where a reading came from and how old it is, such as "From your two corners, 40 s ago".
    public static func source(_ reading: TouchReading?, now: Date) -> String {
        guard let reading else { return "Not measured" }
        let source =
            switch reading.method {
            case .twoCorners, .diagonal: "From your two corners"
            case .base, .across: "From your pinch"
            case .plumb: "From the floor point under it"
            }
        return "\(source), \(age(now.timeIntervalSince(reading.at)))"
    }

    private static func age(_ seconds: TimeInterval) -> String {
        let minute = 60.0
        let hour = 60 * minute
        let day = 24 * hour
        switch seconds {
        case ..<5: return "just now"
        case ..<minute: return "\(Int(seconds)) s ago"
        case ..<hour: return "\(Int(seconds / minute)) min ago"
        case ..<day: return "\(Int(seconds / hour)) h ago"
        case ..<(2 * day): return "yesterday"
        default: return "\(Int(seconds / day)) days ago"
        }
    }

    // MARK: Notes

    public static let ceilingCaveat =
        "Drawing Room measures the floor point you pinch. It does not measure the fixture's height or whether the "
        + "point is straight under it."

    /// A wall piece's designed center and top above the floor, which a tape can check.
    public static func hangingHeight(target: PlacementTarget) -> String {
        let bottom = target.pose.elevation ?? 0
        let center = Length.feetAndInches(bottom + target.size.height / 2)
        return "Center \(center) above the floor, top \(Length.feetAndInches(bottom + target.size.height))."
    }

    public static let sentBack = "The design moved since you placed this."

    public static let alignedAgain = "The room was aligned again since you placed this. Measure it again."

    // MARK: The panel

    public static let entry =
        "Placing follows the room's alignment. Check the outline against two walls you can see."

    public static func header(placed: Int, of count: Int) -> String {
        "PLACE PIECES  \(placed) of \(count)"
    }

    /// A single piece's name, or "Armchair: 1 of 2 placed" for a twin group.
    public static func rowTitle(name: String, placed: Int, of count: Int) -> String {
        count > 1 ? "\(name): \(placed) of \(count) placed" : name
    }

    /// "Skipped", or "1 skipped" in a twin group.
    public static func skipped(_ skipped: Int, of count: Int) -> String {
        count > 1 ? "\(skipped) skipped" : "Skipped"
    }

    /// `fraction` in 0...1.
    public static func fill(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))% filled"
    }

    public static let notSaved =
        "Some placements could not be saved. They may be missing the next time you place this layout's pieces."

    public static let handsDenied =
        "Drawing Room cannot see your hands. Allow hand tracking in Settings, or place by eye and choose "
        + "Place Here Anyway."

    /// While placing, where the ghosts are hidden and no pinch is read.
    public static let trackingLost =
        "The Vision Pro has lost track of the room. Look around it: placing goes on once it is found."
}
