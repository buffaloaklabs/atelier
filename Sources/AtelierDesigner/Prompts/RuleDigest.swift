import AtelierCore
import Foundation

/// The design rules as a model should read them: what each one measures, with its thresholds from `RuleConstants`.
///
/// Each sentence restates what the rule's code measures, not a looser rule of thumb, since the model is judged by the
/// code. A rule this file does not know is described by its name and rationale.
public enum RuleDigest {
    /// Hard rules first, then soft rules by weight (heaviest first, catalog order within a weight), one line each, with
    /// thresholds in meters, degrees or percentages. Every rule in `catalog` is listed, since Core scores every rule in
    /// every room whatever its type.
    public static func text(catalog: RuleCatalog, constants: RuleConstants) -> String {
        let rules = catalog.rules
        let hard = rules.filter { $0.severity == .hard }
        let worst = String(format: "%.2f", RuleReport.worstFindingWeight)
        let rest = String(format: "%.2f", 1 - RuleReport.worstFindingWeight)
        let soft = rules.enumerated().filter { $0.element.severity != .hard }
            .sorted { ($0.element.severity.weight ?? 0, -$0.offset) > ($1.element.severity.weight ?? 0, -$1.offset) }
            .map(\.element)
        var lines = [
            "Terms: an item's front is its local +z side. A bed's head is its back and its foot is its front; a desk's "
                + "front is where its chair goes. A floor item is one with mount floor that is not a rug. Lounge "
                + "seats are sofas, loveseats, sectionals, armchairs and benches.",
            "",
            "Path widths are measured on a grid of \(M.meters(constants.gridCellSize)) cells, to within "
                + "±\(M.preciseMeters(constants.gridCellSize / 2)), so leave at least "
                + "\(M.meters(constants.gridCellSize)) more than each required width.",
            "",
            "Hard rules. A layout that breaks any of these is rejected:",
        ]
        lines += hard.map { rule in "- \(rule.id) (\(rule.name)): \(sentence(for: rule, constants: constants))" }
        lines += [
            "",
            "Soft rules. Each finding scores 1 inside its ideal range and falls to 0 at the edge of its acceptable "
                + "range. A rule with several findings (one per item, window, desk, zone or pair) scores "
                + "\(worst) × its worst finding + \(rest) × the mean of its findings, so one bad finding costs most of "
                + "the rule. The layout's score is the mean of the rules that apply, weighted as shown:",
        ]
        lines += soft.map { rule in
            let weight = String(format: "%g", rule.severity.weight ?? 0)
            return "- \(rule.id) (\(rule.name), weight \(weight)): \(sentence(for: rule, constants: constants))"
        }
        return lines.joined(separator: "\n")
    }

    private static func sentence(for rule: any DesignRule, constants c: RuleConstants) -> String {
        sentences[rule.id.rawValue]?(c) ?? rule.rationale
    }

    private typealias M = PromptFormat

    /// One sentence per standard rule, from the rule's own doc comment and code.
    private static let sentences: [String: @Sendable (RuleConstants) -> String] = [
        // Hard rules.
        "containment": { c in
            "the footprint of every item that stands or lies on the floor (floor items and rugs) lies inside the room "
                + "outline (at most "
                + "\(M.meters(c.containmentTolerance)) outside). A wall-mounted item hangs flat on a wall: its back "
                + "within \(M.meters(c.wallMountTolerance)) of the wall, facing straight out of it within "
                + "\(M.degrees(c.wallMountAngleTolerance)), and fails when its span along the wall and its height range "
                + "both overlap a door, passage or window in that wall (art above a door's head passes). Surface "
                + "items, such as a table lamp or a ceiling light, are not checked."
        },
        "noOverlap": { c in
            "no two items other than rugs overlap in plan where their heights (elevation to elevation plus height) "
                + "also overlap, whatever their mount. Rugs never collide, so furniture may stand on a rug; a TV "
                + "hung on the wall clears the stand below it only when its elevation is at least the stand's height. "
                + "Footprints that run into each other by at most \(M.meters(c.containmentTolerance)) are forgiven, "
                + "the same allowance containment gives a wall; place items touching or apart, never overlapping."
        },
        "fixedFeatureClear": { _ in
            "no floor item overlaps a fixed feature that blocks the floor. This is the only rule that applies to a "
                + "closet feature, and its front is not kept clear: a closet's doors are listed as closet door "
                + "openings, whose approach doorApproachClear keeps clear."
        },
        "doorSwingClear": { _ in
            "no floor item overlaps the quarter circle a door or closet door sweeps as it swings into the room. A "
                + "door whose swing is not recorded is treated as swinging into the room from either end, so both "
                + "quarter circles must stay clear; sliding, pocket and bifold doors and doors that swing outward "
                + "sweep nothing."
        },
        "doorApproachClear": { c in
            "no floor item overlaps the area \(M.meters(c.doorApproachDepth)) deep inside the room in front of any "
                + "door, passage or closet door, across its full width."
        },
        "fireplaceClear": { c in
            "no floor item stands within \(M.meters(c.fireplaceClearance)) in front of a fireplace's front; a rug may."
        },
        "surfaceSupported": { c in
            "every surface item rests on a floor or surface item (not a rug) under it, its elevation within "
                + "\(M.meters(c.restingTolerance)) of that piece's top (its elevation plus its height); a ceiling light "
                + "hangs from the ceiling at any drop (a pendant on a cord may hang well below it), its top at most "
                + "\(M.meters(c.restingTolerance)) above the ceiling."
        },
        "passageConnectivity": { c in
            "every access point can be reached from every door and passage, in two stages. Access points lie "
                + "\(M.meters(c.accessPointOffset)) out from the middle of the edge a person uses: in front of each "
                + "lounge seat, TV stand, sideboard, bookshelf, shelving unit, dresser and wardrobe; beside a bed (both long sides of "
                + "a bed at least \(M.meters(c.wideBedWidth)) wide, the more open side of a narrower one, so a bed at "
                + "least \(M.meters(c.wideBedWidth)) wide cannot have a long side against a wall); beside the middle of a crib's more open long side; behind each dining "
                + "chair and desk chair; and at a desk's chair side. The item's use zone is the rectangle along that "
                + "edge, as long as it and \(M.meters(c.accessZoneDepth)) deep. First, a path at least "
                + "\(M.meters(c.minimumPassageWidth)) wide must come with its center within "
                + "\(M.preciseMeters(c.minimumPassageWidth / 2)) of the use zone (the grown zone). Then the last step "
                + "to the access point may pass through a gap as narrow as \(M.meters(c.sidleWidth)), such as between "
                + "a sofa and its coffee table, but only inside that grown zone; a gap under \(M.meters(c.minimumPassageWidth)) "
                + "anywhere else blocks the way. A path's width is the clear floor between walls, fixed features that "
                + "block the floor and every floor item, however small: a side table, an ottoman, a plant or a floor "
                + "lamp narrows a path as much as a sofa does, while rugs, wall-mounted items and surface items do not. "
                + "Paths are measured from just inside each door or passage, so a "
                + "doorway's own width does not limit them. A room with no door or passage makes every layout invalid."
        },
        // Soft rules.
        "primaryWalkway": { c in
            "the widest path between each pair of doors and passages, and from the main entry (the main entry the "
                + "room description names, else the first door, else the first passage) to the grown zone of "
                + "the largest floor item of each zone (for a dining table, of its chairs), is ideally \(M.meters(c.primaryWalkwayIdeal)) wide and acceptably "
                + "\(M.meters(c.primaryWalkwayAcceptable)). Paths are measured from just inside each door or passage, "
                + "so a doorway's own width does not limit them."
        },
        "routeAvoidsSeating": { c in
            "the route primaryWalkway draws between each pair of doors and passages does not pass between a seat and "
                + "what it faces. For the primary seat of each conversation, media and reading zone with a focal point, "
                + "the viewing corridor is the area between the seat's front edge and the focal item's front edge, or "
                + "the focal point itself when it is not an item (a fireplace's front, an opening, a point on a wall). "
                + "The longest stretch of any one route inside a corridor is ideally \(M.meters(c.routeInCorridorIdeal.upperBound)) "
                + "and acceptably \(M.meters(c.routeInCorridorAcceptable)), so run the way between entries behind the "
                + "seats or beside the group. When the focal point is part of the room (a fireplace or an opening), the "
                + "crossing counts only as far as the room itself, with just the seat in it, leaves a way between the "
                + "two entries around the seat's view: not at all when that way is no wider than "
                + "\(M.meters(c.sidleWidth)), fully when it is as wide as the route, in proportion between. A TV, any "
                + "other focal item and a point on a wall are always judged in full. Not judged in a room with one "
                + "entry."
        },
        "groupOpensToEntry": { c in
            "a conversation, media or reading zone with two or more lounge seats opens toward its entry: the room's "
                + "main entry, else the door or passage nearest the mean of the seats' centers. Seen from just "
                + "inside that entry, the seats span an angle; the share of it covered by the backs "
                + "of seats whose back faces the entry is ideally \(M.percent(c.groupClosedShareIdeal.upperBound)) "
                + "and acceptably \(M.percent(c.groupClosedShareAcceptable)). A seat facing its zone's focal point when "
                + "that is a fixed feature or an opening (a fireplace, a window) is exempt: its back does not count "
                + "while it faces the focal point within \(M.degrees(c.seatingFacingAngleIdeal.upperBound)), counts "
                + "fully beyond \(M.degrees(c.seatingFacingAngleAcceptable.upperBound)), and in proportion between; a "
                + "TV or other focal item earns no exemption. Otherwise place no seat with its back to the way in. A "
                + "zone with one seat is not judged."
        },
        "seatingFacesFocal": { c in
            "in each conversation, media and reading zone with a focal point, the primary seat (the zone's widest "
                + "lounge seat) looks at the focal point. The angle between the seat's facing and the direction from "
                + "the middle of its front edge to the focal point is ideally \(M.degrees(c.seatingFacingAngleIdeal)) "
                + "and acceptably \(M.degrees(c.seatingFacingAngleAcceptable)), and the focal point lies to one side "
                + "of the seat's center line by ideally at most \(M.percent(c.seatingOffsetIdealShare)) of the seat's "
                + "width (at least \(M.meters(c.seatingOffsetIdeal.upperBound))) and acceptably at most "
                + "\(M.percent(c.seatingOffsetAcceptableShare)) of it (at least "
                + "\(M.meters(c.seatingOffsetAcceptable.upperBound))). The worse of the two counts."
        },
        "seatFacesRoom": { c in
            "every sofa, loveseat, sectional and armchair faces into the room, not a wall or a corner: straight ahead "
                + "of its front edge the floor runs to the first wall or fixed feature that blocks the floor for "
                + "ideally \(M.meters(c.seatWallAheadIdeal)) and acceptably \(M.meters(c.seatWallAheadAcceptable)) "
                + "(other items do not count here), and the room's center (the centroid of its outline) lies ideally "
                + "not behind the seat (on or ahead of the line through the seat's center along its front edge) and "
                + "acceptably \(M.meters(c.seatCenterBehindAcceptable)) behind it. The worse of the two counts, unless "
                + "the seat "
                + "faces its zone's focal point: then the angle between its facing and the direction from the middle "
                + "of its front edge to the focal point, ideally \(M.degrees(c.seatingFacingAngleIdeal)) and "
                + "acceptably \(M.degrees(c.seatingFacingAngleAcceptable)), counts instead when it scores better, so "
                + "a seat turned to a TV on a wall, a fireplace or a window is not marked down for that wall. A window "
                + "exempts a seat only when it is the zone's focal point."
        },
        "bedSideAccess": { c in
            "beside each accessed long side of a bed, along the half toward the foot, the clear floor is ideally "
                + "\(M.meters(c.bedSideIdeal)) (\(M.meters(c.bedSideKnee)) still scores "
                + "\(M.number(c.twoTierKneeScore))) and acceptably \(M.meters(c.bedSideAcceptable)); past the foot it is "
                + "ideally \(M.meters(c.bedFootIdeal)) and acceptably \(M.meters(c.bedFootAcceptable)). A crib is judged on its one "
                + "accessed long side alone, along its whole length, with no foot reading. A bench at "
                + "the foot belongs with the bed: facing the way the bed faces (its back to the foot, turned "
                + "ideally \(M.degrees(c.footBenchAngleIdeal)) and acceptably \(M.degrees(c.footBenchAngleAcceptable))), "
                + "its ends within the bed's width (reaching past a side ideally not at all, acceptably "
                + "\(M.meters(c.footBenchOverhangAcceptable))) and ideally \(M.meters(c.footBenchGapIdeal)), "
                + "acceptably \(M.meters(c.footBenchGapAcceptable)) from the foot. Then the foot's clear floor is "
                + "measured past the bench, and the bench needs no walkway to its front, since it is reached beside its "
                + "ends; a bench further off is an obstacle at the foot."
        },
        "seatSidesClear": { c in
            "beside each side edge of a sofa, loveseat, sectional or armchair, a coffee, console or dining table "
                + "standing alongside that side is ideally \(M.meters(c.seatSideTableGapIdeal)) and acceptably "
                + "\(M.meters(c.seatSideTableGapAcceptable)) away; a table only along the last "
                + "\(M.meters(c.edgeOverlapRamp)) of the side counts in part. Side tables and nightstands belong "
                + "beside a seat and are not judged."
        },
        "sofaBackToEntry": { c in
            "a sofa, loveseat or sectional that is not in a conversation, media or reading zone with another lounge "
                + "seat (groupOpensToEntry judges those) does not stand with its back to the room's main entry (else "
                + "the door or passage nearest it): where "
                + "the area \(M.meters(c.doorApproachDepth)) deep in front of that entry lies straight behind the "
                + "sofa, the clear floor from the sofa's back to it is ideally "
                + "\(M.meters(c.sofaBackEntryIdeal)) and acceptably \(M.meters(c.sofaBackEntryAcceptable)). A console "
                + "table, sideboard, bookshelf or shelving unit standing between the sofa and that area screens the part of its back "
                + "it stands along, and a sofa facing a fixed feature or opening its zone names is exempt as groupOpensToEntry "
                + "exempts it."
        },
        "ceilingLightCentered": { c in
            "each ceiling light hangs over the middle of what it lights, judged against whichever it is best "
                + "centered on: a dining table's center (offset ideally \(M.meters(c.ceilingLightTableOffsetIdeal)) "
                + "each way, acceptably \(M.meters(c.ceilingLightTableAcrossAcceptable)) across the table and "
                + "\(M.meters(c.ceilingLightTableAlongAcceptable)) along it); the middle of a zone's floor items, or the "
                + "room's center, the offset along each side of their box ideally "
                + "\(M.percent(c.ceilingLightCenterShareIdeal)) and acceptably "
                + "\(M.percent(c.ceilingLightCenterShareAcceptable)) of the box's extent that way."
        },
        "pendantHeadClearance": { c in
            "a ceiling light's bottom (its elevation) is ideally \(M.meters(c.pendantClearanceIdeal)) and acceptably "
                + "\(M.meters(c.pendantClearanceAcceptable)) above the floor where people walk under it; over a dining "
                + "table, coffee table, desk, bed or seat, where nobody walks, it may hang lower, in the share of the "
                + "light over them."
        },
        "diningClearance": { c in
            "on every side of a dining table, the clear floor from its edge to the nearest wall or item other than "
                + "its own dining chairs (those within \(M.meters(c.diningChairReach)) of it) is ideally "
                + "\(M.meters(c.diningClearanceIdeal)) and acceptably \(M.meters(c.diningClearanceAcceptable)). "
                + "Where the room's own route between two of its doors or passages runs behind a dining chair (within "
                + "\(M.meters(c.diningClearanceWalkwayIdeal.lowerBound)) of the table's edge), that side is ideally "
                + "\(M.meters(c.diningClearanceWalkwayIdeal)), so someone can walk behind a seated diner; "
                + "\(M.meters(c.diningClearanceIdeal.lowerBound)) there scores \(M.number(c.twoTierKneeScore))."
        },
        "doorwayUncrowded": { c in
            "along the wall of each door, closet door and passage, the nearest floor item (not a rug) standing within "
                + "\(M.meters(c.doorApproachDepth)) of that wall is, from each edge of the opening, ideally "
                + "\(M.meters(c.doorwayClearIdeal)) and acceptably \(M.meters(c.doorwayClearAcceptable)) away, "
                + "measured along the wall; one reaching in front of the opening counts as 0. A side with nothing "
                + "beside it is not measured."
        },
        "doorClearDepth": { c in
            "in front of each door, closet door and passage, the floor straight into the room across the opening's "
                + "width is clear of walls, fixed features that block the floor and floor items (not rugs) for "
                + "ideally \(M.meters(c.doorClearDepthIdeal)) and acceptably \(M.meters(c.doorClearDepthAcceptable)) "
                + "(doorApproachClear separately keeps the first \(M.meters(c.doorApproachDepth)) clear)."
        },
        "coffeeTableGap": { c in
            "a coffee table whose center is in front of a sofa, loveseat or sectional and within its width has its "
                + "nearest corner ideally \(M.meters(c.coffeeTableGapIdeal)) and acceptably "
                + "\(M.meters(c.coffeeTableGapAcceptable)) ahead of the seat's front edge."
        },
        "conversationDistance": { c in
            "in a conversation or media zone, two lounge seats whose facings differ by at least "
                + "\(M.degrees(c.conversationFacingAngle)), each turned toward the other rather than away, are ideally \(M.meters(c.conversationDistanceIdeal)) and "
                + "acceptably \(M.meters(c.conversationDistanceAcceptable)) apart, measured between their centers. "
                + "Seats side by side facing the same way are not measured."
        },
        "tvViewingDistance": { c in
            "the distance from the middle of the primary seat's front edge to the middle of the TV's front, divided by "
                + "the screen diagonal (the TV's width divided by \(String(format: "%.4f", c.tvWidthPerDiagonal))), is "
                + "ideally \(M.ratio(c.tvViewingIdeal)) and acceptably \(M.ratio(c.tvViewingAcceptable)). The seat is "
                + "the widest lounge seat in the TV's zone: its own zoneID, else the zone whose focal point it is."
        },
        "focalPointDefined": { _ in
            "every conversation, media and sleeping zone names a focal point that exists: an item (a sleeping zone "
                + "may name its bed), an opening, a fixed feature or a point on a wall. Each zone scores 1 or 0."
        },
        "rugSizing": { c in
            "a rug under a dining table's center runs past the table on every side by ideally "
                + "\(M.meters(c.rugPastDiningTableIdeal)) (acceptably \(M.meters(c.rugPastDiningTableAcceptable))). "
                + "Otherwise a rug that overlaps a bed is that bed's rug and runs past the bed's sides, measured at the "
                + "middle and the foot of each side, by ideally \(M.meters(c.rugPastBedIdeal)) (acceptably "
                + "\(M.meters(c.rugPastBedAcceptable))). Otherwise the rug belongs to the lounge seats of its zone, or, "
                + "with no zone, to the lounge seats standing on it: it runs under each seat's front edge by ideally "
                + "\(M.meters(c.rugUnderSeatIdeal)) (acceptably \(M.meters(c.rugUnderSeatAcceptable))) and past each "
                + "end of a sofa, loveseat or sectional by ideally \(M.meters(c.rugPastSofaIdeal)) (acceptably "
                + "\(M.meters(c.rugPastSofaAcceptable))). Every rug leaves bare floor to the nearest wall or fixed "
                + "feature that blocks the floor of ideally \(M.meters(c.rugBorderIdeal)) (acceptably "
                + "\(M.meters(c.rugBorderAcceptable))), and none when it runs under such a feature; a room-size rug (every "
                + "side within "
                + "\(M.meters(c.roomRugReach)) of a wall) leaves on its widest side ideally "
                + "\(M.meters(c.roomRugBorderIdeal)) (acceptably \(M.meters(c.roomRugBorderAcceptable))), a "
                + "reading that fades out linearly as the widest side goes from \(M.meters(c.roomRugReach)) to "
                + "\(M.meters(c.roomRugReach + c.roomRugReachRamp)) from the wall. A rug under "
                + "none of these is not judged. The worst measurement counts."
        },
        "furnitureScale": { c in
            "a sofa, loveseat or sectional spans ideally \(M.percent(c.sofaToWallIdeal)) and acceptably "
                + "\(M.percent(c.sofaToWallAcceptable)) of the wall behind it; a coffee table's longer side is ideally "
                + "\(M.percent(c.coffeeTableToSofaIdeal)) and acceptably \(M.percent(c.coffeeTableToSofaAcceptable)) of "
                + "its sofa's width; a TV stand under a TV is ideally \(M.ratio(c.tvStandToTVIdeal)) and acceptably "
                + "\(M.ratio(c.tvStandToTVAcceptable)) times the TV's width; floor items cover ideally "
                + "\(M.percent(c.floorCoverageIdeal)) and acceptably \(M.percent(c.floorCoverageAcceptable)) of the "
                + "floor."
        },
        "wallAnchoring": { c in
            "a bookshelf, shelving unit, dresser, TV stand, sideboard, console table, bed or crib has its back ideally "
                + "\(M.meters(c.anchoredBackGapIdeal)) and acceptably \(M.meters(c.anchoredBackGapAcceptable)) from "
                + "the wall behind it, so one standing free in the room scores 0 (a console table may back onto "
                + "another piece instead, and a crib may have its head or either long side to the wall, the nearest "
                + "counting). A sofa, loveseat or "
                + "sectional has \(M.meters(c.sofaAgainstWall)) behind it to the nearest wall or item, or leaves clear "
                + "floor behind it to walk through, ideally \(M.meters(c.sofaWalkwayBehindIdeal)) and acceptably "
                + "\(M.meters(c.sofaWalkwayBehindAcceptable)) deep; a gap in between fails."
        },
        "windowBlocking": { c in
            "no floor item within \(M.meters(c.windowZoneDepth)) in front of a window rises more than "
                + "\(M.meters(c.windowSillAllowance)) above its sill, counting what stands on it: a TV on a low stand "
                + "or a lamp on a side table is measured to its own top. Each window scores 1 or 0."
        },
        "deskChairClearance": { c in
            "from a desk's front edge, the floor is clear of walls and items other than the desk and its chair for "
                + "ideally \(M.meters(c.deskChairClearanceIdeal)) and acceptably "
                + "\(M.meters(c.deskChairClearanceAcceptable))."
        },
        "deskChairAtDesk": { c in
            "each desk chair is judged against one desk, the only desk in its zone, else the desk nearest it. The "
                + "chair's center lies from the desk's seat line (the desk's front edge moved out by half the chair's "
                + "depth and shortened at each end by half the chair's width) by ideally "
                + "\(M.meters(c.deskChairDistanceIdeal)) and acceptably \(M.meters(c.deskChairDistanceAcceptable)); "
                + "for a chair facing its desk that is the gap between the chair's front and the desk's edge. The chair "
                + "faces the desk, turned from facing it by ideally \(M.degrees(c.deskChairAngleIdeal)) and acceptably "
                + "\(M.degrees(c.deskChairAngleAcceptable)). The worse of the two counts."
        },
        "nightstandPairing": { c in
            "each nightstand stands beside the head of its nearest bed, its center within the "
                + "\(M.percent(c.nightstandHeadShare)) of the bed's length nearest the head (scoring 0 at "
                + "\(M.meters(c.nightstandHeadTolerance)) past it), with a gap to the bed of "
                + "ideally \(M.meters(c.nightstandGapIdeal)) and acceptably \(M.meters(c.nightstandGapAcceptable))."
        },
        "frontIsOpen": { c in
            let share = c.frontOpenAcceptableShare
            func depth(_ meters: Double) -> String {
                "\(M.meters(meters)) (scoring 0 at \(M.preciseMeters(meters * share)))"
            }
            func tiers(_ meters: Double, knee: Double) -> String {
                "\(M.meters(meters)) (scoring \(M.number(c.twoTierKneeScore)) at \(M.meters(knee)) and 0 at "
                    + "\(M.preciseMeters(knee * share)))"
            }
            return
                "straight ahead of the front edge of each floor item used from its front, the floor is clear of walls "
                + "and floor items for ideally at least its use depth and acceptably at least "
                + "\(M.percent(share)) of it (for shelving or a dresser, of the depth scoring "
                + "\(M.number(c.twoTierKneeScore))): \(tiers(c.frontUseDepthShelving, knee: c.frontUseDepthShelvingKnee)) "
                + "for a bookshelf or shelving unit, \(tiers(c.frontUseDepthDresser, knee: c.frontUseDepthDresserKnee)) for a dresser, "
                + "\(depth(c.frontUseDepthSmallTable)) for a side "
                + "table or nightstand (its drawer), and \(depth(c.accessZoneDepth)) for a sofa, loveseat, "
                + "sectional, armchair, bench, TV stand, sideboard or wardrobe, so none of them faces a wall or another "
                + "piece at close range. For a lounge seat, coffee tables and ottomans never count, and the TV its "
                + "zone faces (with the stand under it) does not count however near, since coffeeTableGap and "
                + "tvViewingDistance judge those distances; any other item the seat faces counts like anything else. "
                + "Desks, chairs pulled up to a table or desk, beds and other kinds are not judged."
        },
        "alignment": { c in
            "every item that stands or lies on the floor (floor items and rugs), except plants and floor lamps, is "
                + "parallel or perpendicular to its nearest wall, to any wall within "
                + "\(M.meters(c.alignmentWallReach)) of its footprint, or to the room's dominant wall direction, or "
                + "faces one of the room's allowed directions (each wall's direction either way, its perpendicular, "
                + "and the eight 45° steps from the room's main wall direction) wherever it stands, whichever it is "
                + "turned least from: ideally within \(M.degrees(c.alignmentIdeal.upperBound)) and acceptably "
                + "within \(M.degrees(c.alignmentAcceptable.upperBound))."
        },
        "balance": { c in
            "the center of the floor items, weighted by footprint area, lies from the room's center by ideally "
                + "\(M.percent(c.balanceIdeal)) and acceptably \(M.percent(c.balanceAcceptable)) of the diagonal of "
                + "the room's bounding box."
        },
        "deadZone": { c in
            "the largest empty circle touching no item (rugs included), no wall and none of the routes "
                + "primaryWalkway measures (each taken as \(M.meters(c.minimumPassageWidth)) wide) covers ideally "
                + "\(M.percent(c.deadZoneIdeal)) and acceptably \(M.percent(c.deadZoneAcceptable)) of the floor."
        },
        "deskGlare": { c in
            "seen from a desk's center, every window lies more than \(M.degrees(c.deskGlareAngle)) off the desk's "
                + "front-to-back line, so the desk neither faces a window nor backs onto one; light from the side is "
                + "best. Each desk scores 1 or 0."
        },
        "lightingLayers": { c in
            "the room has a ceiling light (kind ceilingLight, mount surface), and every desk chair and every lounge "
                + "seat in a reading or work zone has a floor, table or wall lamp within \(M.meters(c.lampReach)). Pass or "
                + "fail."
        },
    ]
}
