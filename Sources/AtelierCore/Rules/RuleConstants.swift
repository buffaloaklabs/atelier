import Foundation

/// Every threshold the design rules use, in meters, degrees or ratios.
///
/// Prompts quote these values, so the prompts and the validator cannot drift apart. Each property says what it
/// measures, its imperial equivalent, and where it comes from. "Spec section 6" means the value is fixed by the design
/// spec; "interpretation" marks a value the spec leaves open, chosen here and listed for the owner's review.
public struct RuleConstants: Sendable, Equatable {
    // MARK: Hard rules

    /// How far a floor item may poke through the room outline: 0.01 m (about ⅜″). Source: spec section 6,
    /// `containment`.
    public var containmentTolerance = 0.01

    /// How far a wall-mounted item's back may sit from its wall: 0.05 m (about 2″), room for a mounting bracket.
    /// Source: interpretation of spec section 6, `containment` ("wall-mounted items sit on a wall").
    public var wallMountTolerance = 0.05

    /// How far a wall-mounted item may turn away from facing straight out of its wall: 5°. Source: interpretation.
    public var wallMountAngleTolerance = 5.0

    /// How deep the clear area in front of a door, passage or closet door is: 0.76 m (30″). Source: spec section 6,
    /// `doorApproachClear`.
    public var doorApproachDepth = 0.76

    /// How far in front of a fireplace's opening the floor stays clear: 0.91 m (36″). Source: spec section 6,
    /// `fireplaceClear`.
    public var fireplaceClearance = 0.91

    /// The narrowest path that connects an entry to an access point: 0.61 m (24″). Source: spec section 6,
    /// `passageConnectivity`.
    public var minimumPassageWidth = 0.61

    /// The side of an occupancy-grid cell: 0.05 m (about 2″). Source: spec section 6, `passageConnectivity`.
    public var gridCellSize = 0.05

    /// How far out from the middle of an item's accessed edge a person stands to use it: 0.3 m (about 12″). Source:
    /// spec section 6, access points ("seating — 0.3 m in front of the front edge center"), applied to every kind.
    public var accessPointOffset = 0.3

    /// How deep the strip along an accessed edge is, where a person can edge along the item to its access point:
    /// 0.6 m (about 24″), twice the access point's offset. Source: interpretation.
    public var accessZoneDepth = 0.6

    /// The narrowest gap a person turned sideways can edge through inside an access zone, such as the legroom between
    /// a sofa and its coffee table: 0.3 m (about 12″). Source: interpretation.
    public var sidleWidth = 0.3

    /// How far a person steps from the end of a path to stand on its endpoint (a doorway or an access point): 0.3 m
    /// (about 12″). Source: interpretation; it matches the 0.3 m `Opening.interiorPoint(in:)` sits inside a door.
    public var endpointStep = 0.3

    /// Beds at least this wide are reached from both long sides, narrower ones from one: 1.3 m (about 4′ 3″).
    /// Source: spec section 6, access points.
    public var wideBedWidth = 1.3

    /// The widths tried when measuring the widest path between two places, from 0.30 m (12″) to 1.50 m (59″) in
    /// 0.05 m steps plus the 0.61, 0.76 and 0.91 m thresholds. A widest path is reported as the largest of these that
    /// fits. Source: interpretation; the step matches the grid cell.
    public var pathWidthCandidates: [Double] = {
        let steps = stride(from: 0.30, through: 1.5001, by: 0.05).map { ($0 * 100).rounded() / 100 }
        return Array(Set(steps + [0.61, 0.76, 0.91])).sorted()
    }()

    public init() {}

    /// The values above.
    public static let standard = RuleConstants()
}
