import Foundation

/// Every threshold the design rules use, in meters, degrees or ratios.
///
/// Prompts quote these values, so the prompts and the validator cannot drift apart. Each property says what it
/// measures, its imperial equivalent, and where it comes from. "Spec section 6" means the value is fixed by the design
/// spec; "interpretation" marks a value the spec leaves open, chosen here and listed for the owner's review.
public struct RuleConstants: Sendable, Equatable {
    // MARK: Hard rules

    /// How far a floor item may poke through the room outline: 0.01 m (about ⅜″). Source: spec section 6,
    /// `containment`. `noOverlap` allows two items the same depth into each other (ruling of 2026-09-28). A sweep from
    /// an item's edge starts this far behind the edge's line, so a barrier stops it at once only when it reaches this or
    /// more past the edge (rulings of 2026-09-28 and 2026-09-29, M0 re-review F1, M2 review findings 2 and 5).
    public var containmentTolerance = 0.01

    /// How much of its length a swept edge loses at each end: a tenth. The inset is this share of the edge's length,
    /// at least `containmentTolerance` and at most `sweepEndInsetMaximum`, so a wall or item beside a wide strip stops
    /// it only where it reaches that far into the strip: a wall leaning 1° into a desk's 1.4 m chair side is 10 cm into
    /// the strip only after 5.7 m, where with a 1 cm inset it cut the strip short after 0.57 m and the reading changed
    /// 91 mm per millimeter at the rule's 0.91 m. The start behind the edge's line stays `containmentTolerance`, so an
    /// item up to 1 cm into a wall ahead still reads 0. Source: interpretation (ruling of 2026-09-29, M2 chunk A review
    /// finding 2). Cost: something less than the inset into an end of a wide strip, such as a bookshelf 9 cm into a
    /// desk's chair side, does not stop it.
    public var sweepEndInsetShare = 0.1

    /// The largest end inset of a swept edge: 0.10 m (about 4″). See `sweepEndInsetShare`. Source: interpretation
    /// (ruling of 2026-09-29, M2 chunk A review finding 2).
    public var sweepEndInsetMaximum = 0.10

    /// The angle under which the ray `RuleContext.wall(behind:)` casts from an item's back runs along a wall rather
    /// than into it: 5°. A wall the ray starts within `containmentTolerance` of is the wall behind only when the ray
    /// meets it at more than this angle. Sweeps no longer read it: since the rulings on the M0 re-review's F1 and the
    /// M2 chunk A review's finding 2 they stop where a barrier reaches the end inset (`sweepEndInsetShare`) into the
    /// side of the swept strip, or `containmentTolerance` past its start, at any angle. Source:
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

    /// The highest sill a person still walks through: 0.197 m (7¾″), one stair step. A door, passage or closet door
    /// whose sill is higher is a pass-through, like a kitchen's opening over a counter: it is no way in, no route
    /// starts at it, and the rules that keep a doorway clear do not read it (`Opening.isWalkable(maximumSill:)`).
    /// Source: interpretation (decision 631) of the International Residential Code (2021), R311.7.5.1, the highest
    /// riser of a stair, 7¾ in: a sill no higher than one step is stepped over.
    public var walkableSillMaximum = 0.197

    /// How far in front of a fireplace's opening the floor stays clear: 0.91 m (36″). Source: spec section 6,
    /// `fireplaceClear`.
    public var fireplaceClearance = 0.91

    /// The narrowest walkway from an entry to an item's use zone: 0.61 m (24″). Source: spec section 6,
    /// `passageConnectivity`; Panero and Zelnik, *Human Dimension & Interior Space* (1979), the 24 in circulation zone
    /// of its residential drawings (section C2.1, "Corner Lounge Seating with Circulation"; C2.2, "Minimum Dining Area
    /// Width"; C2.3, "Twin Bed/Clearances and Dimensions").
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
    /// legroom between a sofa and its coffee table: 0.35 m (14″). Source: spec section 6, "Reaching an item"; confirmed
    /// in kind by Panero and Zelnik, *Human Dimension & Interior Space* (1979), section C3.3, Reception Spaces,
    /// "Reception Room Seating": 15 in in front of a seat lets the larger person sidestep past, an inch more.
    public var sidleWidth = 0.35

    /// Beds at least this wide are reached from both long sides, narrower ones from one: 1.3 m (about 4′ 3″).
    /// Source: spec section 6, access points.
    public var wideBedWidth = 1.3

    // MARK: Soft rules

    /// The score of a two-tier threshold's middle point (`SoftScore.Knee`): 0.8. Where Panero and Zelnik, *Human
    /// Dimension & Interior Space* (1979), ask more than the figure a rule used before, the book's figure scores 1, the
    /// earlier figure this, and the earlier acceptable limit 0, linear between (decision 272). A score, so no imperial
    /// value. Source: the owner's figure (2026-12-03).
    public var twoTierKneeScore = 0.8

    /// `primaryWalkway`: the widest path between entries and from the main entry to each zone, ideally at least 0.91 m
    /// (36″) and acceptably at least 0.61 m (24″). Source: spec section 6; Panero and Zelnik, *Human Dimension &
    /// Interior Space* (1979), section C8.1, horizontal circulation spaces: 36 in suggested for a single lane, and the
    /// 24 in circulation zone of its residential drawings (`minimumPassageWidth`).
    public var primaryWalkwayIdeal = 0.91...Double.infinity
    public var primaryWalkwayAcceptable = 0.61...Double.infinity

    /// `routeAvoidsSeating`: how far a main route between entries runs through a seat's viewing corridor, the area
    /// between the seat's front and what it faces: ideally not at all, acceptably at most 0.30 m (12″), which allows a
    /// route that clips a corridor's corner. Source: Alexander, *A Pattern Language*, patterns 181 ("The Fire", the
    /// space before the fire "not cut by paths between doors") and 185 ("Sitting Circle", seating "not cut by paths or
    /// movement"); Wharton and Codman, *The Decoration of Houses*, chapter III; the owner's notes of 2026-09-28. The
    /// 0.30 m allowance is interpretation.
    public var routeInCorridorIdeal = 0.0...0.0
    public var routeInCorridorAcceptable = 0.0...0.30

    /// `groupOpensToEntry`: the share of a seating group's near side, seen from its entry, that seat backs close:
    /// ideally none, scoring 0 at one half. Source: Alexander, *A Pattern Language*, pattern 185 ("Sitting Circle", a
    /// circle of seats with an opening toward the room), through the design sources study, and the owner's notes (a
    /// hard way from the dining area to the seating). Measuring the near side as the angle the group spans from the
    /// entry, and the one half, are interpretation (owner decision of 2026-09-30).
    public var groupClosedShareIdeal = 0.0...0.0
    public var groupClosedShareAcceptable = 0.0...0.5

    /// `sofaBackToEntry`: the clear floor from the back of a sofa, loveseat or sectional to the main entry's approach
    /// area (`doorApproachDepth` in from the opening), where the area lies straight behind the seat: ideally at least
    /// 0.91 m (36″), scoring 0 at 0.61 m (24″). Source: Kristen Wolff (Brandon Architects), in Homes & Gardens, "The 10
    /// commandments for arranging living room furniture": "You should never walk directly into the back of a sofa",
    /// with at least 36 in kept for main circulation; Kelly Hoppen, in Ideal Home: "What you don't want is to walk into
    /// the back of a sofa if you can help it" (the four-rules research of 2026-12-02). No source gives a distance from
    /// a door to a sofa's back; the figures match Panero and Zelnik, *Human Dimension & Interior Space* (1979): 36 in
    /// suggested for a single lane of circulation (section C8.1, horizontal circulation spaces) and the 24 in
    /// circulation zone of its residential drawings (C2.1, "Corner Lounge Seating with Circulation"). Applying them to
    /// the floor between a sofa's back and a door's approach is interpretation.
    public var sofaBackEntryIdeal = 0.91...Double.infinity
    public var sofaBackEntryAcceptable = 0.61...Double.infinity

    /// `doorwayUncrowded`: the clear run along a door's, closet door's or passage's wall from each edge of the opening
    /// to the nearest floor item standing within `doorApproachDepth` of that wall, ideally at least 0.46 m (18″),
    /// scoring 0 at 0.15 m (6″). Source: the ADA Standards' 18 in of clear floor beside a door's latch on its pull side
    /// (2010 ADA Standards, 404.2.4.1), applied to both sides of every opening and as a preference, not a requirement;
    /// interpretation (owner decision of 2026-09-29). The 0.15 m is the controller's.
    public var doorwayClearIdeal = 0.46...Double.infinity
    public var doorwayClearAcceptable = 0.15...Double.infinity

    /// `doorClearDepth`: the clear depth straight into the room in front of a door, closet door or passage, across its
    /// width, to the first wall, floor-blocking fixed feature or floor item: ideally at least 1.22 m (48″), scoring 0 at
    /// 0.76 m (30″), `doorApproachDepth`, which `doorApproachClear` already keeps clear. Source: the ADA Standards'
    /// maneuvering clearance at doors (2010 ADA Standards, 404.2.4.1: 48 in on the push side, 60 in on the pull side);
    /// using the smaller for every opening, and as a preference, is interpretation (owner decision of 2026-09-30). The acceptable
    /// limit is meant to equal `doorApproachDepth`; the two are separate properties, and the digest quotes each.
    public var doorClearDepthIdeal = 1.22...Double.infinity
    public var doorClearDepthAcceptable = 0.76...Double.infinity

    /// `coffeeTableGap`: sofa front edge to the coffee table, ideally 0.36–0.46 m (14–18″), scoring 0 under 0.30 m
    /// (12″) and over 0.51 m (20″). Source: Panero and Zelnik, *Human Dimension & Interior Space* (1979), section C2.1,
    /// "Lounge Seating/Clearances" and "…/Clearance Relationships": 16–18 in from a seat's front to the table, the
    /// reach it prefers to room to walk through, and section C3.3, Reception Spaces, "Reception Room Seating", 15–18
    /// in; Merrell et al. (SIGGRAPH 2011) give the same 16–18 in. Widened to 14 in by Houzz, Apartment Therapy and
    /// Homes & Gardens, with Houzz's "at least 12 in, less than 18–20 in" for the limits (the design sources study,
    /// B4).
    public var coffeeTableGapIdeal = 0.36...0.46
    public var coffeeTableGapAcceptable = 0.30...0.51

    /// `seatSidesClear`: the clear floor from a lounge seat's side edge to a coffee, console or dining table standing
    /// beside that side: ideally at least 0.38 m (15″), scoring 0 at contact, 0.01 m (about ⅜″),
    /// `containmentTolerance`. Side tables and nightstands, which belong beside a seat (2 to 6 in from the arm: Evan
    /// Clabots and Laura Lubin, in Homes & Gardens), are not judged. Source: Panero and Zelnik, *Human Dimension &
    /// Interior Space* (1979), section C3.3, Reception Spaces, "Reception Room Seating": 15 in in front of a seat lets
    /// the larger person sidestep past, the nearest figure for where a gap stops being a dead slot and becomes usable.
    /// The book, like every source in the four-rules research of 2026-12-02, gives no clearance between a seat's side
    /// and a table: every drawing puts the coffee table ahead of the seats, so applying the figure to a seat's side,
    /// and the 0.01 m, are interpretation.
    public var seatSideTableGapIdeal = 0.38...Double.infinity
    public var seatSideTableGapAcceptable = 0.01...Double.infinity

    /// `seatSidesClear` and `sofaBackToEntry`: how much of a seat's edge a table or an entry's approach area must run
    /// along before it counts in full: 0.10 m (4″). Something that only touches the end of an edge counts by the length
    /// it runs along over this, so a piece sliding past the corner of a seat has no step. Source: interpretation.
    public var edgeOverlapRamp = 0.10

    /// `conversationDistance`: between the centers of two seats in one conversation or media zone, comfortably 1.2–2.1
    /// m (4′–6′ 11″), scoring 0 at 0.91 m (3′) and at 2.7 m (8′ 10″) and beyond. The sources warn above 2.44 m (8′),
    /// where the score reads 0.43. Source: Merrell et al. (SIGGRAPH 2011), "roughly four to eight feet apart"; Panero
    /// and Zelnik, *Human Dimension & Interior Space* (1979), section C2.1, "Lounge Seating/Clearances": 84–112 in
    /// between two lounge chairs across a coffee table as the maximum for conversation, which brackets the 2.7 m limit;
    /// Hall's social-close zone, 1.2–2.1 m; Sommer (1962), about 1.7 m for comfortable conversation face to face; the
    /// 2.7 m limit is the top of houseplanshelper's head-to-head maximum and the 0.91 m floor Apartment Therapy's "no
    /// less than 3 feet" (the design sources study, B5). Measuring between centers rather than front edges follows the
    /// study; the 0.91 m floor is interpretation.
    public var conversationDistanceIdeal = 1.2...2.1
    public var conversationDistanceAcceptable = 0.91...2.7

    /// Two seats converse when their facings differ by at least 45°; seats side by side facing the same way do not.
    /// Source: interpretation of spec section 6, `conversationDistance`.
    public var conversationFacingAngle = 45.0

    /// A 16:9 screen's width over its diagonal: 0.8716. Source: spec section 6, `tvViewingDistance`.
    public var tvWidthPerDiagonal = 0.8716

    /// `tvViewingDistance`: the primary seat's front edge to the screen, in screen diagonals, ideally 1.2–1.6 (a
    /// field of view of about 40° to 30°), scoring 0 under 0.73 and over 2.5. The sources warn above 2.0, where the
    /// score reads 0.56. Source: SMPTE's 30° field of view (1.63 diagonals, through RTINGS), THX's 40° (1.2), ITU-R
    /// BT.500-14's design distance for 1080p (1.57) and RTINGS's 62° maximum (0.73), through the design sources study
    /// (B6); the 2.5 limit is the popular sources' upper figure (Houzz, Homes & Gardens).
    public var tvViewingIdeal = 1.2...1.6
    public var tvViewingAcceptable = 0.73...2.5

    /// `seatingFacesFocal`: the angle between the primary seat's facing and the direction to the zone's focal point,
    /// ideally at most 15°, acceptably at most 30°. Source: spec section 6.
    public var seatingFacingAngleIdeal = 0.0...15
    public var seatingFacingAngleAcceptable = 0.0...30

    /// `seatFacesRoom`: the clear floor straight ahead of a lounge seat's front edge to the first wall or floor-blocking
    /// fixed feature, ideally at least 1.2 m (about 3′ 11″), scoring 0 at 0.6 m (about 2′). Source: the owner's notes
    /// (a chair that should face the room). The values are interpretation: 1.2 m is `conversationDistanceIdeal`'s
    /// lower bound, the nearest two seated people face each other comfortably, and 0.6 m is `accessZoneDepth`, the
    /// floor a seat's own use takes.
    public var seatWallAheadIdeal = 1.2...Double.infinity
    public var seatWallAheadAcceptable = 0.6...Double.infinity

    /// `seatFacesRoom`: how far the room's center (the outline's centroid) lies behind the line of a lounge seat's
    /// front edge, along its facing: ideally not at all, scoring 0 at 1.0 m (about 3′ 3″). Source: the owner's notes (a
    /// reading chair turned away from the room). Reading "facing into the room" as the center lying ahead of the seat,
    /// and the 1.0 m, are interpretation.
    public var seatCenterBehindIdeal = 0.0...0.0
    public var seatCenterBehindAcceptable = 0.0...1.0

    /// `seatingFacesFocal`: the focal point's sideways offset from the primary seat's center line is ideally at most
    /// `seatingOffsetIdealShare` of the seat's width and acceptably at most `seatingOffsetAcceptableShare` of it, but
    /// never less than these: 0.30 m (12″) ideally and 0.60 m (24″) acceptably. Source: spec section 6 (the fixed
    /// figures, now the minimums); interpretation (the controller's ruling of 2026-09-29) for scaling with the seat.
    public var seatingOffsetIdeal = 0.0...0.30
    public var seatingOffsetAcceptable = 0.0...0.60

    /// `seatingFacesFocal`: the share of the seat's width the focal point may lie off its center line, ideally a
    /// quarter and scoring 0 at half, the seat's end: anyone sitting on a sofa faces a hearth that lies within the
    /// sofa's width. A 2.1 m sofa squared to its wall with the hearth 0.4 m off its center line lost a third of the
    /// rule's score under the fixed figures, which is why repair's snaps sat on its floor. Source: interpretation
    /// (controller's ruling of 2026-09-29).
    public var seatingOffsetIdealShare = 0.25
    public var seatingOffsetAcceptableShare = 0.5

    /// `bedSideAccess`: clear width beside each accessed side of a bed, ideally at least 0.76 m (30″), scoring
    /// `twoTierKneeScore` at `bedSideKnee` and 0 at 0.46 m (18″). Source: Panero and Zelnik, *Human Dimension &
    /// Interior Space* (1979), section C2.3, "Single Bed/Clearances and Dimensions": 26 to 30 in beside a bed about 24
    /// in high to make it, the upper figure taken (decision 272). The acceptable 0.46 m is spec section 6's, which the
    /// book does not support.
    public var bedSideIdeal = 0.76...Double.infinity
    public var bedSideAcceptable = 0.46...Double.infinity

    /// `bedSideAccess`: the knee of the side clearance's two tiers, 0.61 m (24″), the ideal before decision 272.
    /// Source: spec section 6.
    public var bedSideKnee = 0.61

    /// `bedSideAccess`: clear floor past the foot of a bed, ideally at least 0.76 m (30″), acceptably at least
    /// 0.61 m (24″). Source: spec section 6.
    public var bedFootIdeal = 0.76...Double.infinity
    public var bedFootAcceptable = 0.61...Double.infinity

    /// A bench at a bed's foot belongs with the bed (`FootBench`): its back to the foot within 0.15 m (6″) ideally and
    /// at most 0.46 m (18″). Source: Journee Mondiale, "leave roughly 6 to 12 inches of air between the frame and
    /// bench" (an unnamed blog, through the four-rules research of 2026-12-02), taken as the edge of the ideal, since
    /// furniture photography shows benches touching the footboard; the 0.46 m, past which a bench is no longer at the
    /// foot, is interpretation.
    public var footBenchGapIdeal = 0.0...0.15
    public var footBenchGapAcceptable = 0.0...0.46

    /// `FootBench`: how far a bench's end may reach past the side of the bed it stands at: ideally not at all, scoring 0
    /// at 0.15 m (6″). Source: Grey Joyner (Saatva), "slightly shorter in width than the bed", and Chairish, not longer
    /// than the bed's width (the four-rules research); the 0.15 m is interpretation.
    public var footBenchOverhangIdeal = 0.0...0.0
    public var footBenchOverhangAcceptable = 0.0...0.15

    /// `FootBench`: how far a bench is turned from facing the way its bed faces (its back to the foot): ideally at most
    /// 5°, scoring 0 at 15°. Source: interpretation.
    public var footBenchAngleIdeal = 0.0...5
    public var footBenchAngleAcceptable = 0.0...15

    /// `nightstandPairing`: the gap between a nightstand and its bed, ideally at most 0.05 m (2″), acceptably at most
    /// 0.15 m (6″). Source: spec section 6.
    public var nightstandGapIdeal = 0.0...0.05
    public var nightstandGapAcceptable = 0.0...0.15

    /// `nightstandPairing`: a nightstand is beside the head end when its center lies within this share of the bed's
    /// length from the head: one third. Source: interpretation.
    public var nightstandHeadShare = 1.0 / 3

    /// `nightstandPairing`: how far past `nightstandHeadShare` a nightstand's center may stand and still score, falling
    /// to 0 there: 0.15 m (6″). Before it the head measurement's ideal and acceptable ranges were the same, so it
    /// stepped from 1 to 0 at the edge, and a solver placed nightstands a millimeter from losing the rule. Source:
    /// interpretation (the controller's ruling of 2026-09-30 on the Task 9 review's finding 2).
    public var nightstandHeadTolerance = 0.15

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

    /// `rugSizing`: how far past `roomRugReach` the room-size reading fades out: 0.10 m (4″). At a widest side of
    /// `roomRugReach` the rug is fully room-size; at `roomRugReach` plus this, not at all; linearly between, so the reading
    /// does not switch on with a step (a 1 mm move changed the soft score by 0.062). Source: interpretation (the
    /// controller's ruling of 2026-09-30, Task 6b fix round 2). The fade sits above the reach, not below it, so that every
    /// rug the spec calls room-size is still judged fully.
    public var roomRugReachRamp = 0.10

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

    /// `wallAnchoring`: the gap behind a bookshelf or shelving unit, dresser, TV stand, sideboard, console or bed head, ideally at most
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

    /// `frontIsOpen`: the clear floor a bookshelf or other shelving needs in front of it to score 1: 0.76 m (30″).
    /// Source: Panero and Zelnik, *Human Dimension & Interior Space* (1979), section C2.1, "Wall Unit/Access by
    /// Female": 30 in, the smallest of its figures for a kneeling person reaching low storage, which it gives for a
    /// cabinet with doors (decision 272).
    public var frontUseDepthShelving = 0.76

    /// `frontIsOpen`: the knee of shelving's two tiers, 0.61 m (24″), the use depth before decision 272; it scores 0 at
    /// `frontOpenAcceptableShare` of this. Source: Merrell et al., "Interactive Furniture Layout Using Interior Design
    /// Guidelines" (SIGGRAPH 2011), table 1, crediting Panero and Repetto, *Anatomy for Interior Designers* (1975);
    /// secondhand, through Merrell.
    public var frontUseDepthShelvingKnee = 0.61

    /// `frontIsOpen`: the clear floor a dresser needs in front of it to score 1, for its drawers and the person opening
    /// them: 1.07 m (42″). Source: Panero and Zelnik, *Human Dimension & Interior Space* (1979), section C2.3,
    /// "Dresser/Bed Clearances": 42 to 48 in from a dresser's front to the bed, the lower figure taken, as are
    /// Dimensions.com's 1.07–1.22 m (decision 272).
    public var frontUseDepthDresser = 1.07

    /// `frontIsOpen`: the knee of a dresser's two tiers, 0.91 m (36″), the use depth before decision 272; it scores 0
    /// at `frontOpenAcceptableShare` of this. Source: Dimensions.com's dresser clearances (drawer 0.41–0.51 m,
    /// 1.07–1.22 m in all) and the kitchen work aisle of NKBA guideline 6, by analogy, through the design sources study
    /// (B12).
    public var frontUseDepthDresserKnee = 0.91

    /// `frontIsOpen`: the clear floor a side table or nightstand needs in front of it, for a small drawer: 0.40 m
    /// (16″). Source: the controller's figure (rulings of 2026-09-28), unsourced; interpretation.
    public var frontUseDepthSmallTable = 0.40

    /// `frontIsOpen`: the share of an item's use depth at which the clear floor in front of it scores 0: one half. For
    /// shelving and a dresser, whose use depths have two tiers, it is a share of the knee, the use depth before
    /// decision 272, so their acceptable limits stay where they were. Source: interpretation.
    public var frontOpenAcceptableShare = 0.5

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

    /// `windowBlocking`, `surfaceSupported` and repair (`Resting.supports`): a surface item rests on the floor or surface
    /// item whose top lies within this of its elevation and whose footprint overlaps its own most: 0.05 m (2″), and a
    /// ceiling light's top lies at most this above the ceiling. Repair carries what rests on a moved item by the same
    /// reading. Source: interpretation (decisions-log entries 89, 121 and 196; fix rounds 2 and 3 of Task 6).
    public var restingTolerance = 0.05

    /// Repair's settle, before it clears (`LayoutRepairer`): an unlocked surface item that fails `surfaceSupported` is
    /// set on the top of the floor or surface item under its center when that top lies within this below or above its
    /// elevation: 0.15 m (6″). Source: interpretation (decisions-log entry 196): a model's elevation off by a shelf's
    /// thickness or a rounding, not meant for a different piece.
    public var settleReach = 0.15

    /// `deskChairClearance`: clear floor behind a desk's chair side, ideally at least 0.91 m (36″), acceptably at least
    /// 0.76 m (30″). Source: spec section 6; the acceptable 0.76 m is Panero and Zelnik, *Human Dimension & Interior
    /// Space* (1979)'s minimum chair clearance zone behind a desk in a general office (section C3.2).
    public var deskChairClearanceIdeal = 0.91...Double.infinity
    public var deskChairClearanceAcceptable = 0.76...Double.infinity

    /// `deskGlare`: a desk faces or backs onto a window when the window lies within 30° of the desk's front-to-back
    /// axis. Source: spec section 6.
    public var deskGlareAngle = 30.0

    /// `deskChairAtDesk`: how far a desk chair's center stands from its desk's seat line (the desk's front edge moved
    /// out by half the chair's depth, where a chair pulled up to the desk has its center), which for a chair facing its
    /// desk is the gap between the chair's front and the desk's edge: ideally at most 0.15 m (6″), acceptably at most
    /// 0.30 m (12″). Source: inferred from the chair-zone figures of Dimensions.com (a parked chair's seat front within
    /// about 6 in of the desk edge; the design sources study, B9), and the owner's notes of 2026-09-28; interpretation
    /// (decisions-log entry 75 and the rulings of 2026-09-28).
    public var deskChairDistanceIdeal = 0.0...0.15
    public var deskChairDistanceAcceptable = 0.0...0.30

    /// `deskChairAtDesk`: the angle between a desk chair's facing and its desk's facing reversed, ideally at most 15°
    /// (`seatingFacingAngleIdeal`'s value), acceptably at most 45°, a chair swiveled halfway toward the room. Source:
    /// interpretation (owner decision of 2026-09-28, decisions-log entry 75).
    public var deskChairAngleIdeal = 0.0...15
    public var deskChairAngleAcceptable = 0.0...45

    /// `diningClearance`: clear floor from a dining table's edge to the nearest wall or item other than its chairs,
    /// ideally at least 0.91 m (36″), acceptably at least 0.76 m (30″). Source: spec section 6; Panero and Zelnik,
    /// *Human Dimension & Interior Space* (1979), section C2.2, "Minimum Chair Clearance/No Circulation": 36 in for
    /// every chair movement through a meal with nobody passing, and 30–36 in to reach and pull out a chair. Where a
    /// walkway passes behind the diners this is the knee of `diningClearanceWalkwayIdeal`'s two tiers (decision 273).
    public var diningClearanceIdeal = 0.91...Double.infinity
    public var diningClearanceAcceptable = 0.76...Double.infinity

    /// `diningClearance`: where a walkway passes behind a seated diner, the clear floor from the table's edge, ideally
    /// at least 1.22 m (48″), scoring `twoTierKneeScore` at `diningClearanceIdeal`'s 0.91 m and 0 at
    /// `diningClearanceAcceptable`'s 0.76 m. The band behind a diner in which a route counts reaches this far from the
    /// table's edge. Source: Panero and Zelnik, *Human Dimension & Interior Space* (1979), section C2.2: 48 in the
    /// minimum for one lane of circulation behind a seated diner ("Minimum Dining Area Width", and its text) (decisions
    /// 272 and 273).
    public var diningClearanceWalkwayIdeal = 1.22...Double.infinity

    /// `diningClearance`: how long a stretch of the room's route between two entries must run through the band behind a
    /// diner before the walkway counts in full: 0.30 m (12″). A route clipping the band's corner counts in proportion,
    /// so the walkway fades in with no step as a table or chair moves. Source: interpretation (decision 273): shorter
    /// than a chair's width, so a route running along behind one chair counts in full.
    public var diningWalkwayRamp = 0.30

    /// `diningClearance`: a dining chair belongs to a table when it is within 0.5 m (20″) of it. Source:
    /// interpretation.
    public var diningChairReach = 0.5

    /// `lightingLayers`: every reading or work seat has a floor or table lamp within 1.2 m (47″). Source: spec
    /// section 6.
    public var lampReach = 1.2

    /// `ceilingLightCentered`: a ceiling light judged against a dining table, as every light is against every dining
    /// table whatever its zone, hangs over the table's center: its offset from the center is ideally at most 0.08 m
    /// (3″) each way, scoring 0 at 0.15 m (6″) across the table and 0.30 m (12″) along it. Source: Heather Mastrangeli
    /// (Innovatus Design), in Bob Vila: "Center the light on the dining table", with a fixture no wider than the table
    /// less 12 in, so 6 in inside each edge (the four-rules research of 2026-12-02); Panero and Zelnik, *Human
    /// Dimension & Interior Space* (1979), section C2.2, "Minimum Dining Area Width", draws the fixture on the table's
    /// center line, with no tolerance. The 0.08 m ideal and the 0.30 m along the table are interpretation.
    public var ceilingLightTableOffsetIdeal = 0.0...0.08
    public var ceilingLightTableAcrossAcceptable = 0.0...0.15
    public var ceilingLightTableAlongAcceptable = 0.0...0.30

    /// `ceilingLightCentered`: a ceiling light not over a table hangs near the middle of a zone's group or of the room:
    /// its offset along each side of the group's or room's box, as a share of the box's extent that way, is ideally at
    /// most 0.10, scoring 0 at 0.25, where it hangs over the group's outer half. A share, so no imperial value. Source:
    /// Rick Kovac (Golden Lighting), "Center it over the part of the room that functions as the living zone", and Kristie
    /// Barnett (The Decorologist), over the conversation or dining area (the four-rules research); both figures are
    /// interpretation, and the research gave them as shares of the short side.
    public var ceilingLightCenterShareIdeal = 0.0...0.10
    public var ceilingLightCenterShareAcceptable = 0.0...0.25

    /// `pendantHeadClearance`: the height of a ceiling light's bottom above the floor where people walk under it,
    /// ideally at least 2.13 m (7′ 0″), scoring 0 at 1.93 m (6′ 4″). Source: Panero and Zelnik, *Human Dimension &
    /// Interior Space* (1979), section C2.3, "Sleeping Lofts/End Elevation": 84 in, the minimum clearance "based upon
    /// codes" for walking under an overhead obstruction, which they say may be lower where the space under it is not
    /// walked through; the International Residential Code's 7 ft minimum ceiling in habitable rooms and hallways
    /// (R305.1, through the City of Boise's handout #434); Kichler's and Visual Comfort's 7 ft in entries, living rooms
    /// and bedrooms. The 1.93 m is the code's lowest allowance for an obstruction below a basement ceiling (R305.1,
    /// exception 3), about the stature of the 99th-percentile man of the book's 1960–62 survey with shoes (table 2B,
    /// "Stature"); taking it as the zero is interpretation (the pendant research of 2026-12-02, decision 275).
    public var pendantClearanceIdeal = 2.13...Double.infinity
    public var pendantClearanceAcceptable = 1.93...Double.infinity

    // MARK: Profile tendencies

    /// The tendency readings (`TendencyReadings`): a lounge seat counts as floated when its footprint stands at least
    /// 0.30 m (12″) from every wall. No rule reads it. Source: interpretation: more than `sofaAgainstWall`'s 0.15 m,
    /// the gap a "pulled-out" sofa leaves, so a seat counted as floated stands clearly in the room.
    public var floatedWallClearance = 0.30

    /// The tendency readings: a floor piece with a front is tall when its top stands above 1.52 m (60″). No rule reads
    /// it. Source: interpretation: about standing eye height.
    public var tallPieceHeight = 1.52

    /// The tendency readings: a lounge seat is served by a table whose footprint is within 0.60 m (24″) of its own. No
    /// rule reads it. Source: interpretation: a seated arm's reach, which takes in a coffee table at `coffeeTableGap`'s
    /// acceptable distances and an end table at Merrell's 0–0.30 m.
    public var seatTableReach = 0.60

    /// The tendency readings: a piece whose mirror image across its group's axis lies this far from its best partner,
    /// in position plus the differences in width and depth, counts as unmatched: 1.0 m (3′ 3½″). No rule reads it.
    /// Source: interpretation.
    public var symmetryReach = 1.0

    /// `ProfileFit`: how far outside a profile's target a share (a reading from 0 to 1) must be to count as a full
    /// miss, and the unit the distance between two layouts' shares is measured in: 0.25, a quarter of the whole.
    /// Unitless, so no imperial value. No rule reads it. Source: interpretation.
    public var tendencyRatioScale = 0.25

    /// `ProfileFit`: the same for a count (rugs, plants, tall pieces, seating groups): 2.0 pieces. No rule reads it.
    /// Source: interpretation.
    public var tendencyCountScale = 2.0

    /// `ProfileFit`: the same for a density, lamps per 10 m² of floor: 0.5 per 10 m² (about one lamp per 215 ft²).
    /// No rule reads it. Source: interpretation.
    public var tendencyDensityScale = 0.5

    /// `ProfileFit`: the same for a distance (`diningGap`): 1.0 m (3′ 3½″). No rule reads it. Source: interpretation: a
    /// shortfall of a meter is about the width of a walkway and a seat's depth together, a clear miss of a gap meant to
    /// set dining apart from the seating (decisions log entry 237).
    public var tendencyDistanceScale = 1.0

    /// `ProfileYaws`: under a profile that allows angled furniture, the step between the extra yaws from the room's
    /// main direction: 15°. No rule reads it. Source: interpretation: the owner's step (2026-11-24).
    public var profileYawStep = 15.0

    /// The solver under a profile: the weight of the profile's fit in what the search maximizes, the soft score less
    /// this times the fit's mean miss (`ProfileFit.miss`), so the whole term is at most 0.04. Unitless, so no imperial
    /// value. No rule reads it. Source: interpretation: below `droppedItemPenalty` (0.05), so no tendency can buy the
    /// drop of an optional item, and large enough to choose between layouts within a few hundredths of each other.
    public var profileTermWeight = 0.04

    /// The solver under a profile: how much a target's miss may still rise past its cap of 1 in the search's term
    /// (`ProfileFit.searchMiss`): 0.2, so the whole term stays under 1.2 × `profileTermWeight`, 0.048, below
    /// `droppedItemPenalty`. Unitless, so no imperial value. No rule reads it, and the reported miss is unchanged.
    /// Source: interpretation (the controller's ruling on the Task 6 review's I1: a reading far outside its target must
    /// still pull the search toward it).
    public var profileMissTailShare = 0.2

    /// The solver under a profile that `allowsRugsOffDirections`: a rug is also offered turned this far either way
    /// about its center: 20°. No rule reads it. Source: interpretation: a deliberate turn, well past `alignment`'s 8°
    /// acceptable limit, after the research's note on layered, turned rugs in Bohemian rooms.
    public var profileRugTurn = 20.0

    // MARK: Placement

    /// `beside` without a `gapRange` prefers a gap of at most 0.30 m (12″) between the item and its target: a lamp or a
    /// side table beside a seat is within arm's reach. The relation's sense carries no distance; this only ranks poses
    /// and layouts. Source: interpretation (the controller's ruling of 2026-09-29 on the chunk C review's finding 2).
    public var besideDefaultGap = 0.30

    /// `beside` a seat (`FurnitureKind.isSeating`: sofas, loveseats, sectionals, armchairs, benches, desk and dining
    /// chairs) prefers the item's center level with the front two thirds of the seat's side, where a lamp lights a
    /// seated person and a table is in reach, rather than at the seat's back corner. Beside anything else, such as a
    /// bed's head or a desk, the preference is not counted. The relation's sense is the whole side; this only ranks
    /// poses and layouts. A share, so no imperial value. Source: interpretation (the plan's Task 10 triage).
    public var besideFrontShare = 2.0 / 3

    /// The solver's `around`: neighboring chairs on one side of a table keep at least 0.15 m (6″) between them, so a
    /// diner can pull a chair out and sit; a side too short for its chairs at that gap seats fewer, and the rest are left
    /// out. No rule reads it. Source: interpretation (the controller's ruling of 2026-10-01 on the Task 12 review's
    /// finding 2: chairs side by side at 0.000 m came from `around`'s own spacing).
    public var diningChairGap = 0.15

    /// The solver's `around`: the pitch it seats dining chairs at first, center to center along a side: 0.76 m (30″).
    /// Where a table's sides cannot seat every chair at it, `around` falls back to the chair's width plus
    /// `diningChairGap`, 0.60–0.65 m for chairs 0.45–0.50 m wide, about the book's minimal 24 in; the table's sizing
    /// lists the length at that pitch first and the length at this one second. No rule reads it. Source: Panero and
    /// Zelnik, *Human Dimension & Interior Space* (1979), section C2.2, "Optimum Place Setting" and "Minimum Place
    /// Setting": 30 in of table edge per diner optimal, 24 in minimal (decision 274).
    public var diningChairPitch = 0.76

    /// Where the solver hangs a wall-mounted item's center: 1.3 m (about 4′ 3″) above the floor, between a seated
    /// viewer's eye height for a screen (about 1.07 m) and the gallery convention for art (about 1.45 m). Source:
    /// interpretation (the controller's ruling of 2026-09-29 on the chunk C review's finding 9).
    public var wallMountCenterHeight = 1.3

    /// Where the solver and the studio hang a wall lamp's (sconce's) center: 1.6 m (about 5′ 3″) above the floor, above
    /// a standing person's eye line for a lamp beside a bed or chair and below the ceiling of any room the rules judge.
    /// Source: interpretation (decision 930).
    public var wallLampCenterHeight = 1.6

    /// What the solver charges a layout for each optional item of its intent it dropped, in soft score, in every
    /// ranking it makes: 0.05. A layout that drops an optional piece ranks as if it scored 0.05 less, so it wins only
    /// when it scores more than that above one holding the piece. Source: interpretation (the controller's ruling of
    /// 2026-09-30 on the Task 9 review's findings 1 and 6).
    public var droppedItemPenalty = 0.05

    // MARK: Ignored findings

    /// How much further outside its range a length may lie than when its finding was ignored before the ignore stops
    /// covering it: 0.025 m (about 1″), so nudging a piece does not bring a finding back. No rule reads it; the engine
    /// does (`IgnoredFindings.verdict`). Source: interpretation (decision 1406).
    public var ignoredFindingLengthTolerance = 0.025

    /// The same for an angle: 2°. No rule reads it. Source: interpretation (decision 1406).
    public var ignoredFindingAngleTolerance = 2.0

    /// The same for a ratio: 0.02. No rule reads it. Source: interpretation (decision 1406).
    public var ignoredFindingRatioTolerance = 0.02

    /// How far a soft finding's score may fall below its score when ignored before the ignore stops covering it: 0.05.
    /// No rule reads it. Source: interpretation (decision 1406).
    public var ignoredFindingScoreTolerance = 0.05

    /// Per `"<ruleID>/<key>"`, the tolerance where the default for its unit is too tight: one grid cell, 0.05 m (about
    /// 2″), for the walkway widths measured on the clearance field, which move a whole cell at a time. No rule reads
    /// it. Source: interpretation (decision 1406).
    public var ignoredFindingToleranceOverrides: [String: Double] = [
        "passageConnectivity/walkwayWidth": 0.05,
        "passageConnectivity/stepWidth": 0.05,
        "primaryWalkway/walkwayBetweenEntries": 0.05,
        "primaryWalkway/walkwayToZone": 0.05,
    ]

    public init() {}

    /// The values above.
    public static let standard = RuleConstants()
}
