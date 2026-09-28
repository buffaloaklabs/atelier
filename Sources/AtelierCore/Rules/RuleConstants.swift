import Foundation

/// Every threshold the design rules use, in meters, degrees or ratios.
///
/// Prompts quote these values, so the prompts and the validator cannot drift apart. Each property says what it
/// measures, its imperial equivalent, and where it comes from. "Spec section 6" means the value is fixed by the design
/// spec; "interpretation" marks a value the spec leaves open, chosen here and listed for the owner's review.
public struct RuleConstants: Sendable, Equatable {
    // MARK: Hard rules

    /// How far a floor item may poke through the room outline: 0.01 m (about ⅜″). Source: spec section 6,
    /// `containment`. `noOverlap` allows two items the same depth into each other (ruling of 2026-09-28).
    public var containmentTolerance = 0.01

    /// The angle under which a sweep runs along a barrier rather than into it: 5°. A barrier that a moving edge touches
    /// or has crossed by at most `containmentTolerance` stops the sweep at once only when the sweep moves into it at
    /// more than this angle; below it the barrier is beside the edge and does not stop it. An item turned a fraction of
    /// a degree against the wall it touches meets that wall at nearly 90° and reads as touching it, while a wall
    /// running along a moving edge never does. 5° lies above `alignmentIdeal`'s 3°, so every item that `alignment`
    /// reads as square to a wall has that wall beside the edges that run along it, and it caps what a sweep reads
    /// against a barrier it starts within tolerance of at `containmentTolerance / sin 5°`, 0.11 m. Source:
    /// interpretation (ruling of 2026-09-28, final re-review, defect N1).
    public var contactGrazingAngle = 5.0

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

    /// The narrowest walkway from an entry to an item's use zone: 0.61 m (24″). Source: spec section 6,
    /// `passageConnectivity`.
    public var minimumPassageWidth = 0.61

    /// The side of a clearance-field cell: 0.05 m (about 2″). A `RuleContext` uses 0.05 m instead when this lies
    /// outside 0.01…0.25 m. Source: spec section 6, "Measuring widths".
    public var gridCellSize = 0.05

    /// How far out from the middle of an item's accessed edge a person stands to use it: 0.3 m (about 12″). Source:
    /// spec section 6, access points ("seating — 0.3 m in front of the front edge center"), applied to every kind.
    public var accessPointOffset = 0.3

    /// How deep an item's use zone is, the rectangle along its accessed edge: 0.60 m (about 24″). Source: spec
    /// section 6, "Reaching an item".
    public var accessZoneDepth = 0.6

    /// The narrowest gap on the last step from a walkway to an access point, inside the grown use zone, such as the
    /// legroom between a sofa and its coffee table: 0.35 m (14″). Source: spec section 6, "Reaching an item".
    public var sidleWidth = 0.35

    /// Beds at least this wide are reached from both long sides, narrower ones from one: 1.3 m (about 4′ 3″).
    /// Source: spec section 6, access points.
    public var wideBedWidth = 1.3

    // MARK: Soft rules

    /// `primaryWalkway`: the widest path between entries and from the main entry to each zone, ideally at least
    /// 0.91 m (36″) and acceptably at least 0.61 m (24″). Source: spec section 6.
    public var primaryWalkwayIdeal = 0.91...Double.infinity
    public var primaryWalkwayAcceptable = 0.61...Double.infinity

    /// `coffeeTableGap`: sofa front edge to the coffee table, ideally 0.41–0.46 m (16–18″), acceptably 0.35–0.55 m
    /// (14–22″). Source: spec section 6.
    public var coffeeTableGapIdeal = 0.41...0.46
    public var coffeeTableGapAcceptable = 0.35...0.55

    /// `conversationDistance`: between the front edges of two seats in one conversation or media zone, ideally
    /// 1.8–2.7 m (6′–8′ 10″), acceptably 1.0–3.0 m (3′ 3″–9′ 10″). Source: spec section 6.
    public var conversationDistanceIdeal = 1.8...2.7
    public var conversationDistanceAcceptable = 1.0...3.0

    /// Two seats converse when their facings differ by at least 45°; seats side by side facing the same way do not.
    /// Source: interpretation of spec section 6, `conversationDistance`.
    public var conversationFacingAngle = 45.0

    /// A 16:9 screen's width over its diagonal: 0.8716. Source: spec section 6, `tvViewingDistance`.
    public var tvWidthPerDiagonal = 0.8716

    /// `tvViewingDistance`: the primary seat's front edge to the screen, in screen diagonals, ideally 1.5–2.0,
    /// acceptably 1.2–2.5. Source: spec section 6.
    public var tvViewingIdeal = 1.5...2.0
    public var tvViewingAcceptable = 1.2...2.5

    /// `seatingFacesFocal`: the angle between the primary seat's facing and the direction to the zone's focal point,
    /// ideally at most 15°, acceptably at most 30°. Source: spec section 6.
    public var seatingFacingAngleIdeal = 0.0...15
    public var seatingFacingAngleAcceptable = 0.0...30

    /// `seatingFacesFocal`: the focal point's sideways offset from the primary seat's center line, ideally at most
    /// 0.30 m (12″), acceptably at most 0.60 m (24″). Source: spec section 6.
    public var seatingOffsetIdeal = 0.0...0.30
    public var seatingOffsetAcceptable = 0.0...0.60

    /// `bedSideAccess`: clear width beside each accessed side of a bed, ideally at least 0.61 m (24″), acceptably at
    /// least 0.46 m (18″). Source: spec section 6.
    public var bedSideIdeal = 0.61...Double.infinity
    public var bedSideAcceptable = 0.46...Double.infinity

    /// `bedSideAccess`: clear floor past the foot of a bed, ideally at least 0.76 m (30″), acceptably at least
    /// 0.61 m (24″). Source: spec section 6.
    public var bedFootIdeal = 0.76...Double.infinity
    public var bedFootAcceptable = 0.61...Double.infinity

    /// `nightstandPairing`: the gap between a nightstand and its bed, ideally at most 0.05 m (2″), acceptably at most
    /// 0.15 m (6″). Source: spec section 6.
    public var nightstandGapIdeal = 0.0...0.05
    public var nightstandGapAcceptable = 0.0...0.15

    /// `nightstandPairing`: a nightstand is beside the head end when its center lies within this share of the bed's
    /// length from the head: one third. Source: interpretation.
    public var nightstandHeadShare = 1.0 / 3

    /// `rugSizing`: how far a rug runs under each seat's front edge, ideally at least 0.15 m (6″), acceptably at least
    /// 0 (the front legs on its edge). Source: spec section 6 (ideal); interpretation (acceptable).
    public var rugUnderSeatIdeal = 0.15...Double.infinity
    public var rugUnderSeatAcceptable = 0.0...Double.infinity

    /// `rugSizing`: how far a rug runs past each end of a sofa, ideally at least 0.15 m (6″), acceptably at least 0
    /// (as wide as the sofa). Source: spec section 6 (ideal); interpretation (acceptable).
    public var rugPastSofaIdeal = 0.15...Double.infinity
    public var rugPastSofaAcceptable = 0.0...Double.infinity

    /// `rugSizing`: how far a dining rug runs past the table on every side, ideally at least 0.61 m (24″), acceptably
    /// at least 0.45 m (18″). Source: spec section 6 (ideal); interpretation (acceptable).
    public var rugPastDiningTableIdeal = 0.61...Double.infinity
    public var rugPastDiningTableAcceptable = 0.45...Double.infinity

    /// `rugSizing`: how far a bedroom rug runs past the bed's sides, ideally at least 0.45 m (18″), acceptably at least
    /// 0.30 m (12″). Source: spec section 6 (ideal); interpretation (acceptable).
    public var rugPastBedIdeal = 0.45...Double.infinity
    public var rugPastBedAcceptable = 0.30...Double.infinity

    /// `rugSizing`: the bare floor between a rug and the nearest wall, ideally at least 0.25 m (10″), acceptably at
    /// least 0.10 m (4″). Source: spec section 6 (ideal); interpretation (acceptable).
    public var rugBorderIdeal = 0.25...Double.infinity
    public var rugBorderAcceptable = 0.10...Double.infinity

    /// `rugSizing`: for a room-size rug (every side within `roomRugReach` of a wall), the widest bare-floor border,
    /// ideally at most 0.60 m (24″), acceptably at most 0.90 m (35″). Source: spec section 6 (ideal);
    /// interpretation (acceptable, and applying the upper bound only to room-size rugs).
    public var roomRugBorderIdeal = 0.0...0.60
    public var roomRugBorderAcceptable = 0.0...0.90
    public var roomRugReach = 0.90

    /// `furnitureScale`: a sofa's width as a share of the wall behind it, ideally at most 2/3, acceptably at most 3/4.
    /// Source: spec section 6.
    public var sofaToWallIdeal = 0.0...(2.0 / 3)
    public var sofaToWallAcceptable = 0.0...0.75

    /// `furnitureScale`: a coffee table's length as a share of its sofa's, ideally 1/2–2/3, acceptably 0.4–0.8.
    /// Source: spec section 6 (ideal); interpretation (acceptable).
    public var coffeeTableToSofaIdeal = 0.5...(2.0 / 3)
    public var coffeeTableToSofaAcceptable = 0.4...0.8

    /// `furnitureScale`: a TV stand's width over its TV's, ideally at least 1, acceptably at least 0.85.
    /// Source: spec section 6 (ideal); interpretation (acceptable).
    public var tvStandToTVIdeal = 1.0...Double.infinity
    public var tvStandToTVAcceptable = 0.85...Double.infinity

    /// `furnitureScale`: the share of the floor that floor-occupying items cover (rugs excluded), ideally 20–50%,
    /// acceptably 15–60%. Source: spec section 6.
    public var floorCoverageIdeal = 0.20...0.50
    public var floorCoverageAcceptable = 0.15...0.60

    /// `wallAnchoring`: the gap behind a bookshelf, dresser, TV stand, sideboard, console or bed head, ideally at most
    /// 0.08 m (3″), acceptably at most 0.15 m (6″). Source: spec section 6 (ideal, and 0.15 m as the start of the
    /// failing range).
    public var anchoredBackGapIdeal = 0.0...0.08
    public var anchoredBackGapAcceptable = 0.0...0.15

    /// `wallAnchoring`: a sofa is anchored within 0.15 m (6″) of what is behind it. Source: spec section 6.
    public var sofaAgainstWall = 0.0...0.15

    /// `wallAnchoring`: a sofa floating with a walkway behind it has at least 0.91 m (36″) there, and at least 0.60 m
    /// (24″) acceptably; 0.15–0.60 m behind it fails. Source: spec section 6 (0.91 m, 0.15–0.60 m); interpretation
    /// (the ramp from 0.60 to 0.91 m).
    public var sofaWalkwayBehindIdeal = 0.91...Double.infinity
    public var sofaWalkwayBehindAcceptable = 0.60...Double.infinity

    /// `alignment`: how far a floor item is turned from parallel or perpendicular to the walls it lines up with,
    /// ideally at most 3°, acceptably at most 8°. Source: spec section 6.
    public var alignmentIdeal = 0.0...3
    public var alignmentAcceptable = 0.0...8

    /// `alignment`: an item may line up with any wall within this distance of its footprint, not only the nearest:
    /// 1.0 m (about 3′ 3″). Source: ruling of 2026-09-28 (final review, finding 6), for a chair beside a bay.
    public var alignmentWallReach = 1.0

    /// `balance`: the distance from the floor items' area-weighted center to the room's center, as a share of the
    /// room's bounding-box diagonal, ideally at most 0.10, acceptably at most 0.25. Source: spec section 6.
    public var balanceIdeal = 0.0...0.10
    public var balanceAcceptable = 0.0...0.25

    /// `deadZone`: the largest empty circle touching no item, wall or walkway, as a share of the floor, ideally at
    /// most 25%, acceptably at most 40%. Source: spec section 6.
    public var deadZoneIdeal = 0.0...0.25
    public var deadZoneAcceptable = 0.0...0.40

    /// `windowBlocking`: how deep the area in front of a window is: 0.30 m (12″). Source: spec section 6.
    public var windowZoneDepth = 0.30

    /// `windowBlocking`: how far above the sill a floor item near a window may reach: 0.10 m (4″). Source: spec
    /// section 6.
    public var windowSillAllowance = 0.10

    /// `deskChairClearance`: clear floor behind a desk's chair side, ideally at least 0.91 m (36″), acceptably at
    /// least 0.76 m (30″). Source: spec section 6.
    public var deskChairClearanceIdeal = 0.91...Double.infinity
    public var deskChairClearanceAcceptable = 0.76...Double.infinity

    /// `deskGlare`: a desk faces or backs onto a window when the window lies within 30° of the desk's front-to-back
    /// axis. Source: spec section 6.
    public var deskGlareAngle = 30.0

    /// `diningClearance`: clear floor from a dining table's edge to the nearest wall or item other than its chairs,
    /// ideally at least 0.91 m (36″), acceptably at least 0.76 m (30″). Source: spec section 6.
    public var diningClearanceIdeal = 0.91...Double.infinity
    public var diningClearanceAcceptable = 0.76...Double.infinity

    /// `diningClearance`: a dining chair belongs to a table when it is within 0.5 m (20″) of it. Source:
    /// interpretation.
    public var diningChairReach = 0.5

    /// `lightingLayers`: every reading or work seat has a floor or table lamp within 1.2 m (47″). Source: spec
    /// section 6.
    public var lampReach = 1.2

    public init() {}

    /// The values above.
    public static let standard = RuleConstants()
}
