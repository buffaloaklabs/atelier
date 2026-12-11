import AtelierCore
import Foundation

/// The alignment's words on the headset (decision 528): lengths in feet and inches, distances in whole centimeters.
public enum AlignmentText {
    /// What the fit found, and what to do when it is unsure.
    public static func fitWords(_ fit: AlignmentFit?) -> String {
        guard let fit else { return noWallsSeen }
        switch fit.confidence {
        case .confident:
            return "Matched \(fit.matchedWallCount) of \(fit.planWallCount) walls."
        case .noWallsSeen:
            return noWallsSeen
        case .tooFewWalls(let matched):
            return "Matched \(matched) of \(fit.planWallCount) walls. Look around at the walls, or use two corners."
        case .onlyParallelWalls:
            return "Matched only walls that face each other, so the room could slide along them. Look at another wall, "
                + "or use two corners."
        case .ambiguous:
            return chooseTurn
        }
    }

    /// While choosing among the turns a room fits.
    public static let chooseTurn = "The room fits more than one way. Choose the turn that matches, or use two corners."

    static let noWallsSeen = "No walls found yet. Look around the room."

    /// "Corner 1: look at the corner between wall-1 (12′ 0″) and wall-2 (10′ 6″) and pinch. Aim anywhere up its
    /// height." `lengths` holds each wall's length by ID.
    public static func cornerPrompt(_ corner: PlanCorner, number: Int, lengths: [String: Double]) -> String {
        let walls = corner.wallIDs.map { id in
            lengths[id].map { "\(id) (\(Length.feetAndInches($0)))" } ?? id
        }
        return "Corner \(number): look at the corner between \(walls.joined(separator: " and ")) and pinch. Aim "
            + "anywhere up its height."
    }

    /// What to check after two corners; nil when nothing needs it.
    public static func cornerCheck(_ check: CornerAlignment) -> String? {
        var lines: [String] = []
        if abs(check.distanceDifference) > RoomAlignment.cornerWarningDifference {
            let centimeters = Int((abs(check.distanceDifference) * 100).rounded())
            let way = check.distanceDifference > 0 ? "farther apart" : "closer together"
            lines.append(
                "The corners are \(centimeters) cm \(way) than the plan says. Check that you pinched the right corners."
            )
        }
        if check.orderInDoubt {
            lines.append("The corners may be the wrong way round. Pinch corner 1 first, then corner 2.")
        }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    /// Why two corners were refused.
    public static func cornerError(_ error: CornerAlignmentError) -> String {
        switch error {
        case .needTwoCorners: "Pinch two corners."
        case .tooClose: "Those corners are too close together. Pinch the two corners named, at least a meter apart."
        case .invalidPoint: "That point could not be read. Pinch the corner again."
        }
    }

    public static let trackingLost =
        "The Vision Pro has lost track of the room. The pieces come back when it finds it again."

    public static func anotherRoom(_ name: String) -> String {
        "This is another room, \(name). Align it to see it."
    }

    public static func invalidLine(_ summary: String) -> String {
        "This layout \(summary)."
    }
}
