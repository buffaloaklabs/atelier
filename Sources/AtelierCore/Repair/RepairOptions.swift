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
    /// Whether snapping turns rugs as it turns other items: `true` by default, and when absent from a file; the solver
    /// passes `false` under a profile that `allowsRugsOffDirections`, so a rug the profile turned stays turned.
    public var snapsRugs: Bool
    /// Whether snapping turns floor furniture with a front onto the nearest of a profile's extra yaws
    /// (`ProfileYaws.yaws(for:zone:in:layout:angled:)`: the room's directions, every 15° step from the main direction
    /// and, for a lounge seat, the yaw facing its zone's focal point from where it stands) rather than the room's
    /// directions alone, and leaves an item already on one of them: `false` by default, and when absent from a file;
    /// the solver passes `true` under a profile that `allowsAngledFurniture`. The set needs nothing of the profile but
    /// that flag, so the options carry the flag, not the profile.
    public var extraYaws: Bool
    /// The items the caller locked for this repair alone, to leave them where they stand in a closet, though the owner
    /// did not lock them: a rejection then says so instead of calling them locked (decision 1476). Never written to a
    /// file, and it changes no result but those words.
    public var heldItemIDs: Set<String> = []

    public init(
        maximumPasses: Int = 8,
        maximumDisplacementPerItem: Double = 0.75,
        softScoreFloor: Double = 0.95,
        snap: Bool = true,
        allowResize: Bool = false,
        batchSize: Int = 1,
        snapsRugs: Bool = true,
        extraYaws: Bool = false
    ) {
        self.maximumPasses = maximumPasses
        self.maximumDisplacementPerItem = maximumDisplacementPerItem
        self.softScoreFloor = softScoreFloor
        self.snap = snap
        self.allowResize = allowResize
        self.batchSize = max(batchSize, 1)
        self.snapsRugs = snapsRugs
        self.extraYaws = extraYaws
    }

    private enum CodingKeys: String, CodingKey {
        case maximumPasses, maximumDisplacementPerItem, softScoreFloor, snap, allowResize, batchSize, snapsRugs
        case extraYaws
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = RepairOptions()
        self.init(
            maximumPasses: try container.decode(Int.self, forKey: .maximumPasses),
            maximumDisplacementPerItem: try container.decode(Double.self, forKey: .maximumDisplacementPerItem),
            softScoreFloor: try container.decode(Double.self, forKey: .softScoreFloor),
            snap: try container.decode(Bool.self, forKey: .snap),
            allowResize: try container.decode(Bool.self, forKey: .allowResize),
            batchSize: try container.decode(Int.self, forKey: .batchSize),
            snapsRugs: try container.decodeIfPresent(Bool.self, forKey: .snapsRugs) ?? defaults.snapsRugs,
            extraYaws: try container.decodeIfPresent(Bool.self, forKey: .extraYaws) ?? defaults.extraYaws)
    }

    /// Eight passes, 0.75 m per item, a floor of 0.95 of the input's soft score, snapping on, no resizing, one candidate
    /// judged at a time.
    public static let standard = RepairOptions()
}
