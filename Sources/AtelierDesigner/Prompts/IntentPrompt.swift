import AtelierCore
import Foundation
import FoundationModels

/// The prompt that asks a model for a design intent in the relation vocabulary, which the solver then places (the
/// intent path). It shares the direct prompt's room description, kept items, brief, rule digest, furniture table and
/// image note, and replaces coordinates with relations.
public enum IntentPrompt {
    /// The instructions and the prompt (`sections(room:brief:playbook:coverings:finishes:keptPieces:appearance:)`,
    /// rendered).
    public static func build(
        room: Room, brief: DesignBrief, playbook: Playbook? = nil, coverings: Bool = false,
        finishes: Bool = false, keptPieces: [String: KeptPieceStyle] = [:], appearance: AppearanceNotes? = nil
    ) -> (instructions: String, prompt: String) {
        (
            instructions,
            PromptSection.render(
                sections(
                    room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
                    keptPieces: keptPieces, appearance: appearance))
        )
    }

    /// The type an intent call's answer decodes as, chosen as `DirectLayoutPrompt.answerType(coverings:finishes:)`
    /// chooses a direct call's.
    static func answerType(coverings: Bool, finishes: Bool) -> any IntentAnswer.Type {
        switch (coverings, finishes) {
        case (false, false): IntentProposal.self
        case (true, false): IntentProposalWithCoverings.self
        case (false, true): IntentProposalWithSurfaces.self
        case (true, true): IntentProposalWithCoveringsAndSurfaces.self
        }
    }

    /// The answer format as JSON Schema: `IntentProposal`'s generation schema (or with window coverings when
    /// `coverings` is true and wall and floor finishes when `finishes` is), with sorted keys.
    public static func schemaText(coverings: Bool, finishes: Bool = false) -> String {
        let schema = answerType(coverings: coverings, finishes: finishes).generationSchema
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(schema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The answer format as JSON Schema: `IntentProposal`'s generation schema, with sorted keys.
    public static var schemaText: String {
        schemaText(coverings: false)
    }

    /// The instructions every intent call carries.
    public static let instructions = """
        You are an interior designer. You plan the furniture for one room from its measured plan, for the person \
        described in the brief. Write the rationale in American English.

        You do not place anything. You state a design intent: the zones, the items with the range of sizes each may \
        take, and how the items relate to each other and to the room, in the relations listed below. A solver then \
        places every item, turning each to one of the room's own directions, and checks the result against the design \
        rules. Never give coordinates or yaws. The walls, openings and fixed features are fixed. Use only the kinds, \
        mounts, zone purposes and relations the answer format allows.

        \(Conventions.framePromptText)
        """

    /// The prompt's sections, in order: `room`, `kept` (only when the brief keeps items), `keptStyles` (only when a
    /// kept item has a note in `keptPieces`, as on the direct path; decision 1065), `appearance` (only when
    /// `appearance` has notes, or with `finishes` when `room` has some to make; decisions 1265 and 1268), `brief`,
    /// `requirements`, `rules`, the playbook's sections when `playbook` is given (as
    /// `DirectLayoutPrompt.sections(room:brief:playbook:)` inserts them), `coverings` (only when `coverings` is true),
    /// `finishes` (only when `finishes` is true; decision 1267), `furniture`, `relations` and `procedure`. With
    /// `playbook` `nil` and `coverings` and `finishes` `false`, they are byte for byte the ones before the playbook
    /// existed.
    public static func sections(
        room: Room, brief: DesignBrief, playbook: Playbook? = nil, coverings: Bool = false,
        finishes: Bool = false, keptPieces: [String: KeptPieceStyle] = [:], appearance: AppearanceNotes? = nil
    ) -> [PromptSection] {
        var sections = [PromptSection(id: "room", title: "The room", body: RoomDescriber.describe(room))]
        if let about = RoomAboutSection.section(room) { sections.append(about) }
        // The note comes last, after what relations may name, so it invites no relation (decision 1317).
        let shown = ClosetItemsNote.shown(brief.keptItems, in: room)
        let list = shown.items.isEmpty ? nil : DirectLayoutPrompt.kept(shown.items) + "\n\n" + keptRelations
        if let section = DirectLayoutPrompt.keptSection(list, note: shown.note) { sections.append(section) }
        if let styles = DirectLayoutPrompt.keptStyles(
            shown.items.map(\.id), notes: keptPieces, closing: DirectLayoutPrompt.keptStylesClosing)
        {
            sections.append(styles)
        }
        if let looks = AppearancePromptSection.section(
            AppearancePromptSection.notes(appearance, room: room, coverings: coverings, finishes: finishes),
            closing: AppearancePromptSection.designerClosing)
        {
            sections.append(looks)
        }
        sections += [
            PromptSection(id: "brief", title: "The brief", body: brief.text),
            PromptSection(id: "requirements", title: "Requirements", body: requirements(brief)),
        ]
        let (withPlaybook, selection) = PlaybookSection.inserting(
            into: sections + fixedSections, brief: brief, playbook: playbook, forIntent: true,
            includeCoveringGuidance: coverings)
        return DirectLayoutPrompt.inserting(
            coverings: coverings, finishes: finishes, room: room, selection: selection, into: withPlaybook)
    }

    /// The sections every case's prompt ends with, the same whatever the room and brief: `rules`, `furniture`,
    /// `relations` and `procedure`.
    public static var fixedSections: [PromptSection] {
        let constants = RuleConstants.standard
        return [
            PromptSection(
                id: "rules", title: "Design rules", body: RuleDigest.text(catalog: .standard, constants: constants)),
            PromptSection(
                id: "furniture", title: "Typical furniture sizes",
                body: FurnitureTable.text(kinds: FurnitureKind.allCases.filter { $0 != .other })),
            PromptSection(id: "relations", title: "Relations", body: relations(constants)),
            PromptSection(id: "procedure", title: "How to work", body: procedure(constants)),
        ]
    }

    /// What the intent path adds to the direct prompt's kept items: how relations may use them.
    static let keptRelations =
        "A kept item is placed already and keeps its ID. Your relations may name it as a target (a coffee table "
        + "inFrontOf a kept sofa), and the relation then places your item by it, since a kept item never moves. Do not "
        + "list a kept item again among your items."

    /// The sentence added after the prompt when the plan image is attached: the direct prompt's.
    public static let imageNote = DirectLayoutPrompt.imageNote

    /// Everything an intent call tells the model that does not depend on the case: the instructions, the fixed
    /// sections, the image note and the answer format's schema. An eval run on the intent path stores it, with its
    /// digest.
    public static func templateText(coverings: Bool, finishes: Bool = false) -> String {
        "=== instructions ===\n\(instructions)\n=== fixed sections ===\n\(PromptSection.render(fixedSections))\n"
            + "=== image note ===\n\(imageNote)\n"
            + "=== schema ===\n\(schemaText(coverings: coverings, finishes: finishes))\n"
    }

    public static var templateText: String {
        templateText(coverings: false)
    }

    /// The instructions and prompt one case sends, as an eval run stores them.
    public static func caseText(
        room: Room, brief: DesignBrief, playbook: Playbook? = nil, coverings: Bool = false, finishes: Bool = false,
        appearance: AppearanceNotes? = nil
    ) -> String {
        let (instructions, prompt) = build(
            room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
            appearance: appearance)
        return "=== instructions ===\n\(instructions)\n=== prompt ===\n\(prompt)\n"
    }

    private static func requirements(_ brief: DesignBrief) -> String {
        let zones = brief.requiredZones.map(\.rawValue).joined(separator: ", ")
        let kinds = brief.requiredKinds.map(\.rawValue).joined(separator: ", ")
        return [
            "- Zones: \(zones.isEmpty ? "none required" : zones). Include a zone with each of these purposes.",
            "- Item kinds: \(kinds.isEmpty ? "none required" : kinds). Include at least one item of each kind, and "
                + "mark it required.",
            "- Give every item the zoneID of one of your zones.",
        ].joined(separator: "\n")
    }

    private typealias M = PromptFormat

    /// The relation vocabulary: each relation with the fields it reads, its sense (which the solver never breaks) and
    /// its preferences (which rank layouts), every number from `constants`.
    static func relations(_ c: RuleConstants) -> String {
        var lines = [
            "Each relation has a sense and may have preferences. The sense is a hard requirement: the solver only "
                + "places an item where every relation on it holds. When no place in the room meets an item's senses, "
                + "an optional item is left out of the layout and reported, and a required item leaves no layout at "
                + "all, even where the rules alone would accept it. "
                + "Preferences only rank the layouts the solver finds. A relation reads only the fields listed for it "
                + "and ignores the rest.",
            "",
            "Targets: target names an item, an opening, a fixed feature or a point on a wall, and targetKind says "
                + "which (item, opening, feature or wallPoint); for a wallPoint, targetOffset is the meters along the "
                + "wall from its start. A target's front is an item's or feature's front edge, an opening's width "
                + "facing into the room, or a wall point's whole wall. Left and right are as seen by someone "
                + "standing in front of the target looking at its front. A gap is the shortest distance between the item's footprint and the "
                + "target's footprint, opening or point. Distances are in meters, and a range needs both minimum and "
                + "maximum above 0; leave both out to take the default. near takes only maximum, and awayFrom only "
                + "minimum.",
            "",
        ]
        lines += order.map { "- \($0.rawValue): \(description(of: $0, c))" }
        return lines.joined(separator: "\n")
    }

    /// The order the relations are taught in: those that place an item against the room, then those that place it by
    /// one target, then those over several items, then the two that only rank. Every `Relationship.Tag` once.
    static let order: [Relationship.Tag] = [
        .againstWall, .inCorner, .inRoom, .faces, .facesFocalPoint, .inFrontOf, .beside, .centeredOn, .seatedAt,
        .flanking, .around, .onRug, .near, .awayFrom,
    ]

    /// One relation's fields, sense and preferences.
    static func description(of tag: Relationship.Tag, _ c: RuleConstants) -> String {
        let backGap = M.meters(c.anchoredBackGapIdeal.upperBound)
        switch tag {
        case .againstWall:
            return "fields item and walls (one wall ID, or none for any wall). Sense: the item's back runs along the "
                + "wall, parallel to it, both ends of its back within \(backGap) of it. No preferences."
        case .inRoom:
            return "field item. Sense: the item stands out in the room, every point of its footprint at least "
                + "\(M.meters(c.minimumPassageWidth)) from every wall and every fixed feature that blocks the floor. "
                + "No preferences."
        case .inCorner:
            return "fields item and walls (the two walls of a corner, or none for any corner). Sense: the item's back "
                + "is against one of two walls that meet at a corner whose inside angle is under 180°, and its "
                + "footprint is within \(backGap) of the other wall. No preferences."
        case .near:
            return "fields item, target and maximum (required). No sense: the item may stand anywhere. Preference: a "
                + "gap of at most maximum."
        case .awayFrom:
            return "fields item, target and minimum (required). No sense. Preference: a gap of at least minimum."
        case .inFrontOf:
            return "fields item, target, and minimum and maximum for the gap. Sense: the item's center lies ahead of "
                + "the target's front and within its width. Preference: a gap in the range; with none, a coffee "
                + "table in front of a sofa, loveseat or sectional prefers \(M.meters(c.coffeeTableGapIdeal))."
        case .beside:
            return "fields item, target, side (left, right or either), and minimum and maximum for the gap. Sense: "
                + "for an item, the item's center lies beyond the target's side edge on that side, alongside the "
                + "target; for an opening, beyond its end along the wall, and for a wall point, to that side of the "
                + "point, in either case in the room ahead of the wall; at any distance. Preferences: a gap in the "
                + "range; with none, at most \(M.meters(c.besideDefaultGap)), within arm's reach; and beside a seat (a "
                + "sofa, loveseat, sectional, armchair, bench or chair), the item's center level with the front "
                + "\(M.percent(c.besideFrontShare)) of the seat's side."
        case .centeredOn:
            return "fields item and target. Sense: the item's center lies within half the target's width of the "
                + "target's center line (within \(M.meters(c.gridCellSize)) for a wall point). Preference: centered "
                + "within \(M.meters(c.gridCellSize))."
        case .faces:
            return "fields item, target, and minimum and maximum for the distance from the middle of the item's front "
                + "edge to the target. Sense: the item turns to the room direction nearest the bearing from its center "
                + "to the target. Preference: that distance in the range."
        case .facesFocalPoint:
            return "fields item, and minimum and maximum for the distance. Sense: as faces, toward the focal point of "
                + "the item's zone (the zone needs one), with that point within "
                + "\(M.degrees(c.seatingFacingAngleAcceptable.upperBound)) of the item's facing and off its center "
                + "line by no more than half the item's width (or \(M.meters(c.seatingOffsetAcceptable.upperBound)), "
                + "whichever is more). Preferences: within \(M.degrees(c.seatingFacingAngleIdeal.upperBound)), and off "
                + "the center line by no more than a quarter of its width (or "
                + "\(M.meters(c.seatingOffsetIdeal.upperBound)), whichever is more); the distance in the range. Use it "
                + "for the main seat of every conversation, media and reading zone."
        case .seatedAt:
            return "fields item (a desk chair) and target (the desk's ID). Sense: the chair's center within "
                + "\(M.meters(c.deskChairDistanceAcceptable.upperBound)) of the line where a chair sits at the desk's "
                + "front, facing the desk within \(M.degrees(c.deskChairAngleAcceptable.upperBound)). Preferences: "
                + "within \(M.meters(c.deskChairDistanceIdeal.upperBound)) and "
                + "\(M.degrees(c.deskChairAngleIdeal.upperBound))."
        case .flanking:
            return "fields items and target. Sense: each item stands beside a side of the target's back end (for a "
                + "bed, the head's \(M.percent(c.nightstandHeadShare)) of its length; otherwise its whole depth), "
                + "facing the same way as the target; with two or more items, both sides are used; at any distance. "
                + "Preferences: each gap at most \(M.meters(c.nightstandGapIdeal.upperBound)), and each item's back "
                + "within \(M.meters(c.nightstandGapIdeal.upperBound)) of the target's back line (for an opening or "
                + "wall point, the wall)."
        case .around:
            return "fields items (chairs) and target (a table, with targetKind item). Sense: each chair stands beyond "
                + "one of the table's sides and within its length, facing straight into it, its front edge within "
                + "\(M.meters(c.deskChairDistanceAcceptable.upperBound)) of the table. Chairs go on the long sides "
                + "first and at an end only when no long-side seat is free. Preference: chairs spaced evenly along "
                + "each side, within \(M.meters(c.gridCellSize))."
        case .onRug:
            return "fields items, target (the rug's ID) and legs (all, front or off). Sense: with all, every item's "
                + "footprint lies on the rug; with front, each item's front edge runs at least "
                + "\(M.meters(c.rugUnderSeatIdeal.lowerBound)) onto it; with off, no footprint touches it. The solver "
                + "sizes the rug, inside your range, from what stands on it, so give the rug a wide range. Preference: "
                + "the rug runs past a dining "
                + "table's every side by \(M.meters(c.rugPastDiningTableIdeal)), past a bed's sides by "
                + "\(M.meters(c.rugPastBedIdeal)), and past a sofa's ends by \(M.meters(c.rugPastSofaIdeal))."
        }
    }

    /// How to work, with the lamps' reach from `c.lampReach`.
    static func procedure(_ c: RuleConstants) -> String {
        """
        1. Decide the zones, and choose each one's focal point: an opening, a fixed feature, a point on a wall or an \
        item that is not one of the zone's own seats (a sleeping zone may name its bed).
        2. List the items, each in one zone, with a size range for each dimension inside the typical sizes above. Mark \
        an item required when the design fails without it; an optional item may be left out so the rest fit. Mark \
        the pieces each zone is built around as anchors (sofa, bed, desk, dining table, TV stand).
        3. Light every room: one ceiling light for general light, and a lamp within \(M.meters(c.lampReach)) of every \
        desk chair and every reading seat: a floor lamp beside the chair or seat, a table lamp on the desk \
        (centeredOn the desk), or, for a chair or bed that stands against a wall, a wall lamp (a sconce, mount \
        wall) related beside it, which hangs on the wall at the seat's side. A wall lamp is task light only, never \
        the room's general light. beside with no range only prefers the lamp within arm's reach, and the lighting rule \
        judges each lamp's reach of its seat, so keep them close: give the beside a range when the room is tight.
        4. Relate every item to its anchor or to the room: anchors against a wall or facing the zone's focal point, \
        the main seat of each conversation, media and reading zone facing its focal point, a coffee table in front \
        of the sofa, nightstands flanking the bed, chairs around the table, a desk chair seated at its desk, lamps \
        (floor, table or wall) beside their seats or on their desks, rugs under what stands on them.
        5. State only what the room can hold. An optional item whose relations no place meets is left out of the \
        layout, and a required one leaves no layout at all. An item placed only by beside or flanking goes nowhere \
        else, so give it a target with free floor beside it. Do not give one item relations that contradict each \
        other.
        """
    }
}
