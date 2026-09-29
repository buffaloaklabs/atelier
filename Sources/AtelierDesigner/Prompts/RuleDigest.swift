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
        "passageConnectivity": { c in
            "every access point can be reached from every door and passage, in two stages. Access points lie "
                + "\(M.meters(c.accessPointOffset)) out from the middle of the edge a person uses: in front of each "
                + "lounge seat, TV stand, sideboard, bookshelf, dresser and wardrobe; beside a bed (both long sides of "
                + "a bed at least \(M.meters(c.wideBedWidth)) wide, the more open side of a narrower one, so a bed at "
                + "least \(M.meters(c.wideBedWidth)) wide cannot have a long side against a wall); behind each dining "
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
        "seatingFacesFocal": { c in
            "in each conversation, media and reading zone with a focal point, the primary seat (the zone's widest "
                + "lounge seat) looks at the focal point. The angle between the seat's facing and the direction from "
                + "the middle of its front edge to the focal point is ideally \(M.degrees(c.seatingFacingAngleIdeal)) "
                + "and acceptably \(M.degrees(c.seatingFacingAngleAcceptable)), and the focal point lies to one side "
                + "of the seat's center line by ideally \(M.meters(c.seatingOffsetIdeal)) and acceptably "
                + "\(M.meters(c.seatingOffsetAcceptable)). The worse of the two counts."
        },
        "bedSideAccess": { c in
            "beside each accessed long side of a bed, along the half toward the foot, the clear floor is ideally "
                + "\(M.meters(c.bedSideIdeal)) and acceptably \(M.meters(c.bedSideAcceptable)); past the foot it is "
                + "ideally \(M.meters(c.bedFootIdeal)) and acceptably \(M.meters(c.bedFootAcceptable))."
        },
        "diningClearance": { c in
            "on every side of a dining table, the clear floor from its edge to the nearest wall or item other than "
                + "its own dining chairs (those within \(M.meters(c.diningChairReach)) of it) is ideally "
                + "\(M.meters(c.diningClearanceIdeal)) and acceptably \(M.meters(c.diningClearanceAcceptable))."
        },
        "coffeeTableGap": { c in
            "a coffee table whose center is in front of a sofa, loveseat or sectional and within its width has its "
                + "nearest corner ideally \(M.meters(c.coffeeTableGapIdeal)) and acceptably "
                + "\(M.meters(c.coffeeTableGapAcceptable)) ahead of the seat's front edge."
        },
        "conversationDistance": { c in
            "in a conversation or media zone, two lounge seats whose facings differ by at least "
                + "\(M.degrees(c.conversationFacingAngle)), each turned toward the other rather than away, are ideally \(M.meters(c.conversationDistanceIdeal)) and "
                + "acceptably \(M.meters(c.conversationDistanceAcceptable)) apart, measured between the middles of "
                + "their front edges. Seats side by side facing the same way are not measured."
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
                + "\(M.meters(c.rugBorderAcceptable))); a room-size rug (every side within "
                + "\(M.meters(c.roomRugReach)) of a wall) leaves on its widest side ideally "
                + "\(M.meters(c.roomRugBorderIdeal)) (acceptably \(M.meters(c.roomRugBorderAcceptable))). A rug under "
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
            "a bookshelf, dresser, TV stand, sideboard, console table or bed has its back ideally "
                + "\(M.meters(c.anchoredBackGapIdeal)) and acceptably \(M.meters(c.anchoredBackGapAcceptable)) from "
                + "the wall behind it, so one standing free in the room scores 0 (a console table may back onto "
                + "another piece instead). A sofa, loveseat or "
                + "sectional has \(M.meters(c.sofaAgainstWall)) behind it to the nearest wall or item, or leaves clear "
                + "floor behind it to walk through, ideally \(M.meters(c.sofaWalkwayBehindIdeal)) and acceptably "
                + "\(M.meters(c.sofaWalkwayBehindAcceptable)) deep; a gap in between fails."
        },
        "windowBlocking": { c in
            "no floor item within \(M.meters(c.windowZoneDepth)) in front of a window rises more than "
                + "\(M.meters(c.windowSillAllowance)) above its sill (elevation plus height). Each window scores 1 or 0."
        },
        "deskChairClearance": { c in
            "from a desk's front edge, the floor is clear of walls and items other than the desk and its chair for "
                + "ideally \(M.meters(c.deskChairClearanceIdeal)) and acceptably "
                + "\(M.meters(c.deskChairClearanceAcceptable))."
        },
        "nightstandPairing": { c in
            "each nightstand stands beside the head of its nearest bed, its center within the "
                + "\(M.percent(c.nightstandHeadShare)) of the bed's length nearest the head, with a gap to the bed of "
                + "ideally \(M.meters(c.nightstandGapIdeal)) and acceptably \(M.meters(c.nightstandGapAcceptable))."
        },
        "alignment": { c in
            "every item that stands or lies on the floor (floor items and rugs), except plants and floor lamps, is "
                + "parallel or perpendicular to its nearest wall, to any wall within "
                + "\(M.meters(c.alignmentWallReach)) of its footprint, or to the room's dominant wall direction, "
                + "whichever it is turned least from: ideally within \(M.degrees(c.alignmentIdeal.upperBound)) and acceptably "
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
                + "seat in a reading or work zone has a floor or table lamp within \(M.meters(c.lampReach)). Pass or "
                + "fail."
        },
    ]
}
