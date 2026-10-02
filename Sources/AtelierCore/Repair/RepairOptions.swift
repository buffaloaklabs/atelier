import Foundation

/// How far `LayoutRepairer` may go.
public struct RepairOptions: Codable, Sendable, Equatable {
    /// How many hard failures repair clears, one move each, before it gives up (`passesExhausted`).
    public var maximumPasses: Int
    /// How far one item's center may move from where it stood, in meters: 0.75 m (about 2′ 6″). Source:
    /// interpretation.
    public var maximumDisplacementPerItem: Double
    /// The least soft score a repaired layout may keep, as a fraction of the input's: 0.95. Repair clears hard failures
    /// and squares items; a result that loses more than 5% of the score has rearranged the design rather than fixed it,
    /// and a person is better served by the original with its failure named. Source: interpretation (ruling of
    /// 2026-09-28 on the plan's revision, point 4).
    public var softScoreFloor: Double
    /// Whether items turned a few degrees off the room's directions are turned onto them first
    /// (`RoomDirections.snapTolerance`).
    public var snap: Bool
    /// Whether an item may be made smaller, within its kind's typical sizes, when no move clears a failure.
    public var allowResize: Bool
    /// How many candidates are judged at once: 1 by default, since a caller such as a solver may run many repairs at
    /// once; a single repair (the command line) may pass the processor count. Candidates after the one taken in a
    /// batch are discarded unrecorded, so it changes the time only, never the result.
    public var batchSize: Int

    public init(
        maximumPasses: Int = 8,
        maximumDisplacementPerItem: Double = 0.75,
        softScoreFloor: Double = 0.95,
        snap: Bool = true,
        allowResize: Bool = false,
        batchSize: Int = 1
    ) {
        self.maximumPasses = maximumPasses
        self.maximumDisplacementPerItem = maximumDisplacementPerItem
        self.softScoreFloor = softScoreFloor
        self.snap = snap
        self.allowResize = allowResize
        self.batchSize = max(batchSize, 1)
    }

    /// Eight passes, 0.75 m per item, a floor of 0.95 of the input's soft score, snapping on, no resizing, one candidate
    /// judged at a time.
    public static let standard = RepairOptions()
}
