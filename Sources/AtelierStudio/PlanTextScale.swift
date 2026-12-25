import AtelierCore
import Foundation

/// The `PlanOptions.textScale` a plan pane builds its scenes with, so the plan's text keeps about one size on screen
/// whatever the pane's fitted scale (decision 420).
///
/// A pane draws a scene at `PlanViewport.scale` view points per scene unit, text included, so without this a small room
/// in a large pane draws its labels two or three times their size, and a large room in a narrow pane draws them at
/// four or five points. The text scale is chosen so that the look's largest label size comes to `targetPoints` on
/// screen; the smaller sizes the builder tries when a label does not fit keep their proportion to it. Where the room
/// is drawn too small to hold its labels at that size, the pane takes a smaller one, down to `floorPoints`
/// (`candidates`, `choose`). A pane chooses again only when its fitted scale moves by more than `tolerance` from the
/// one it chose for, so a small resize keeps the scenes as they are.
public struct PlanTextScale: Sendable, Equatable {
    /// The largest label's size on screen, in points, when the room holds its labels at that size.
    public static let targetPoints = 11.0
    /// The smallest the largest label is drawn on screen, in points, however crowded the plan.
    public static let floorPoints = 8.0
    /// Each smaller size tried is this fraction of the one before.
    public static let step = 0.9
    /// How close above the floor a step may come before the floor takes its place, as a fraction of the floor.
    public static let nearFloor = 0.03
    /// The text scales allowed: past these the text would be larger than the room or smaller than a few points.
    public static let range = 0.2...5.0
    /// A pane whose fitted scale is within this fraction of the one the text scale was chosen for keeps it.
    public static let tolerance = 0.1

    /// The text scale the scenes are built at.
    public private(set) var current: Double
    /// The fitted scale `current` was chosen for; `nil` until the pane is first measured.
    public private(set) var fittedScale: Double?

    public init(current: Double = 1, fittedScale: Double? = nil) {
        self.current = current
        self.fittedScale = fittedScale
    }

    /// The text scale that draws `look`'s largest label at `points` in a pane of `viewportScale` view points per scene
    /// unit, within `range`; `nil` for a pane with no scale.
    public static func textScale(
        viewportScale: Double, points: Double = targetPoints, look: PlanOptions.Look = .blueprint
    ) -> Double? {
        guard viewportScale > 0, viewportScale.isFinite, let largest = PlanOptions.labelSizes(for: look).first else {
            return nil
        }
        return min(max(points / (largest * viewportScale), range.lowerBound), range.upperBound)
    }

    /// The text scales to try in a pane of `viewportScale`, largest first: the target's, then each `step` smaller,
    /// down to the floor's; empty for a pane with no scale. `target` is the largest label's size, which the phone takes
    /// from the text size set in iOS (decision 1713).
    public static func candidates(
        viewportScale: Double, target: Double = targetPoints, look: PlanOptions.Look = .blueprint
    ) -> [Double] {
        var scales: [Double] = []
        var points = target
        // A step within `nearFloor` of the floor would build nearly the same plan as the floor's: the floor stands in.
        while points > floorPoints * (1 + nearFloor) {
            if let scale = textScale(viewportScale: viewportScale, points: points, look: look) { scales.append(scale) }
            points *= step
        }
        if let floor = textScale(viewportScale: viewportScale, points: floorPoints, look: look) { scales.append(floor) }
        var unique: [Double] = []
        for scale in scales where !unique.contains(scale) { unique.append(scale) }
        return unique
    }

    /// The largest of `candidates` whose plans leave no more labels unplaced than the fewest any candidate leaves:
    /// `unplaced` counts the labels without a clean spot in the pane's plans built at a text scale. The first
    /// candidate that leaves none is taken without trying the rest.
    /// `shouldStop`, asked before each candidate, abandons the choice (`nil`).
    public static func choose(
        from candidates: [Double], shouldStop: () -> Bool = { false }, unplaced: (Double) -> Int
    ) -> Double? {
        var counts: [(scale: Double, count: Int)] = []
        for scale in candidates {
            if shouldStop() { return nil }
            let count = unplaced(scale)
            if count == 0 { return scale }
            counts.append((scale, count))
        }
        guard let fewest = counts.map(\.count).min() else { return nil }
        return counts.first { $0.count == fewest }?.scale
    }

    /// Whether a pane now fitted at `viewportScale` should choose its text scale again: it has not chosen yet, or its
    /// fitted scale moved by more than `tolerance`. Never for a pane with no scale.
    public func needsChoosing(viewportScale: Double) -> Bool {
        guard viewportScale > 0, viewportScale.isFinite else { return false }
        guard let fittedScale else { return true }
        return abs(viewportScale / fittedScale - 1) > PlanTextScale.tolerance
    }

    /// Takes a choice: the scenes are now built at `textScale`, chosen for a pane fitted at `viewportScale`.
    public mutating func adopt(_ textScale: Double, fittedScale viewportScale: Double) {
        current = textScale
        fittedScale = viewportScale
    }
}
