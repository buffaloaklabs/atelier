import AtelierCore
import Foundation
import FoundationModels

/// One titled part of a prompt. Prompts are built as an ordered list of sections, so a later section (such as the
/// design playbook of spec section 8) can be inserted by name without rewriting the others.
public struct PromptSection: Sendable, Equatable {
    /// A stable name for code, such as `rules`.
    public var id: String
    /// The heading the model sees.
    public var title: String
    public var body: String

    public init(id: String, title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }

    /// The sections as Markdown, each under a `## title` heading.
    public static func render(_ sections: [PromptSection]) -> String {
        sections.map { "## \($0.title)\n\n\($0.body)" }.joined(separator: "\n\n")
    }
}

/// The prompt that asks a model for a complete layout with coordinates (spec section 8, the direct path).
public enum DirectLayoutPrompt {
    /// The instructions (the model's role, the language, that its coordinates will be measured, and the coordinate
    /// conventions) and the prompt (`sections(room:brief:playbook:coverings:finishes:keptPieces:appearance:)`,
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

    /// The type a direct call's answer decodes as: `LayoutProposal`, or the type that adds what is asked for. Each
    /// combination has its own, so asking for one thing never changes the schema of a call that does not.
    static func answerType(coverings: Bool, finishes: Bool) -> any LayoutAnswer.Type {
        switch (coverings, finishes) {
        case (false, false): LayoutProposal.self
        case (true, false): LayoutProposalWithCoverings.self
        case (false, true): LayoutProposalWithSurfaces.self
        case (true, true): LayoutProposalWithCoveringsAndSurfaces.self
        }
    }

    /// The answer format as JSON Schema: `LayoutProposal`'s generation schema (or with window coverings when
    /// `coverings` is true and wall and floor finishes when `finishes` is), whose guides the model reads, with sorted
    /// keys.
    public static func schemaText(coverings: Bool, finishes: Bool = false) -> String {
        let schema = answerType(coverings: coverings, finishes: finishes).generationSchema
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(schema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The answer format as JSON Schema: `LayoutProposal`'s generation schema, whose guides the model reads, with
    /// sorted keys. The session sends the model this schema with every call.
    public static var schemaText: String {
        schemaText(coverings: false)
    }

    /// The instructions every direct-layout call carries.
    public static let instructions = """
        You are an interior designer. You lay out furniture in one room from its measured plan, for the person \
        described in the brief. Write every name and rationale in American English.

        Return coordinates for every item; they will be measured and checked against the design rules, and a layout \
        that breaks a hard rule is rejected. The walls, openings and fixed features are fixed: work around them \
        exactly as given. Use only the kinds, mounts and zone purposes the answer format allows.

        \(Conventions.promptText)
        """

    /// The prompt's sections, in order: `room`, `kept` (only when the brief keeps items), `keptStyles` (only when a
    /// kept item has a note in `keptPieces`; decision 1065), `appearance` (only when `appearance` has notes, or with
    /// `finishes` when `room` has some to make; decisions 1265 and 1268), `brief`, `requirements`, `rules`, then, with
    /// a `playbook`, the sections `PlaybookSection` gives for the brief's room type and profile (`playbook`, `profile`,
    /// `personal`, each when it has something to say), then `coverings` (only when `coverings` is true), `finishes`
    /// (only when `finishes` is true; decision 1267), then `furniture` and `procedure`. With `playbook` `nil` and
    /// `coverings` and `finishes` `false`, the sections are the ones this prompt had before the playbook existed, byte
    /// for byte, whatever the brief's `profileID`, and with no `keptPieces` the sections are the ones before kept
    /// pieces' styles existed. With `appearance` `nil` or empty, they are the ones before the room's appearance could
    /// be told. With `coverings`, the notes leave out the room's window coverings, which their own section lists.
    public static func sections(
        room: Room, brief: DesignBrief, playbook: Playbook? = nil, coverings: Bool = false,
        finishes: Bool = false, keptPieces: [String: KeptPieceStyle] = [:], appearance: AppearanceNotes? = nil
    ) -> [PromptSection] {
        var sections = [PromptSection(id: "room", title: "The room", body: RoomDescriber.describe(room))]
        if let about = RoomAboutSection.section(room) { sections.append(about) }
        let shown = ClosetItemsNote.shown(brief.keptItems, in: room)
        if let section = keptSection(shown.items.isEmpty ? nil : kept(shown.items), note: shown.note) {
            sections.append(section)
        }
        if let styles = keptStyles(shown.items.map(\.id), notes: keptPieces, closing: keptStylesClosing) {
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
            into: sections + fixedSections, brief: brief, playbook: playbook, forIntent: false,
            includeCoveringGuidance: coverings)
        return inserting(coverings: coverings, finishes: finishes, room: room, selection: selection, into: withPlaybook)
    }

    /// `sections` with those that ask for window `coverings` and for wall and floor `finishes`, in that order, right
    /// before `furniture`; `sections` as given when neither is asked.
    static func inserting(
        coverings: Bool, finishes: Bool, room: Room, selection: PlaybookSelection?, into sections: [PromptSection]
    ) -> [PromptSection] {
        var asked: [PromptSection] = []
        if coverings { asked.append(CoveringsPromptSection.section(room: room, selection: selection)) }
        if finishes { asked.append(AppearancePromptSection.proposalSection(room: room, selection: selection)) }
        var result = sections
        result.insert(contentsOf: asked, at: result.firstIndex { $0.id == "furniture" } ?? result.endIndex)
        return result
    }

    /// The sections every case's prompt ends with, the same whatever the room and brief: `rules`, `furniture` and
    /// `procedure`.
    public static var fixedSections: [PromptSection] {
        [
            PromptSection(
                id: "rules", title: "Design rules",
                body: RuleDigest.text(catalog: .standard, constants: .standard)),
            PromptSection(
                id: "furniture", title: "Typical furniture sizes",
                body: FurnitureTable.text(kinds: FurnitureKind.allCases.filter { $0 != .other })),
            PromptSection(id: "procedure", title: "How to work", body: procedure),
        ]
    }

    /// The sentence added after the prompt when the plan image is attached.
    public static let imageNote = "The attached image is the plan above, seen from above, with the same IDs."

    /// Everything a direct-layout call tells the model that does not depend on the case: the instructions, the fixed
    /// sections, the image note and the answer format's schema. An eval run stores it, with its digest, so runs made
    /// with different prompts can be told apart.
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

    /// What the planner is asked of the kept pieces' styles.
    static let keptStylesClosing = "Propose items that go with these pieces."

    /// The section `keptStyles`, "The kept pieces' styles" (decision 1065): one line per item of `order` with a note,
    /// in that order, then `closing`; `nil` when none has a note. Words only: the profiles by title.
    static func keptStyles(
        _ order: [String], notes: [String: KeptPieceStyle], closing: String
    ) -> PromptSection? {
        let lines = order.compactMap { id -> String? in
            guard let note = notes[id] else { return nil }
            var parts: [String] = []
            if !note.typical.isEmpty { parts.append("typical of \(PromptFormat.list(note.typical))") }
            if !note.compatible.isEmpty { parts.append("compatible with \(PromptFormat.list(note.compatible))") }
            // The name is a product page's, quoted as data and cleaned again here (decision 1071).
            return
                "- \(QuotedName.id(id)): the person's \"\(QuotedName.clean(note.pieceName))\", \(parts.joined(separator: "; "))"
        }
        guard !lines.isEmpty else { return nil }
        return PromptSection(
            id: "keptStyles", title: "The kept pieces' styles",
            body: "The person owns or has chosen these kept pieces, in these styles. Each name in quotation marks is a "
                + "product's name as its page gives it.\n" + lines.joined(separator: "\n")
                + "\n" + closing)
    }

    /// The section `kept`: `list`, what the prompt says of the kept items it shows, then `note`, the line naming the
    /// kept items it does not (`ClosetItemsNote`, decision 1317), on a line of its own; `nil` with neither.
    static func keptSection(_ list: String?, note: String?) -> PromptSection? {
        let parts = [list, note].compactMap { $0 }
        guard !parts.isEmpty else { return nil }
        return PromptSection(
            id: "kept", title: "Items the person is keeping", body: parts.joined(separator: "\n\n"))
    }

    static func kept(_ items: [PlacedItem]) -> String {
        "These items are already placed; do not move or duplicate them. They are added to your layout as they "
            + "are, so leave them out of your items. You may name them as focal points and design around them.\n"
            + keptLines(items)
    }

    /// One line per kept item: its kind, name, size, center, yaw, mount, elevation, footprint corners and front edge,
    /// and its zone when it has one, with `asksForZone` a reminder to include that zone.
    static func keptLines(_ items: [PlacedItem], asksForZone: Bool = true) -> String {
        let lines = items.map { item in
            var line =
                "- \(QuotedName.id(item.id)): \(item.kind.rawValue) \"\(QuotedName.id(item.name))\", \(PromptFormat.number(item.size.width)) wide, "
                + "\(PromptFormat.number(item.size.depth)) deep, \(PromptFormat.number(item.size.height)) high, center "
                + "\(PromptFormat.point(item.position)), yaw \(String(format: "%.0f", item.yawDegrees)), mount "
                + "\(item.mount.rawValue), elevation \(PromptFormat.meters(item.elevation)); footprint corners "
                + PromptFormat.points(item.footprint.corners) + "; front edge from "
                + "\(PromptFormat.point(item.footprint.frontEdge.a)) to \(PromptFormat.point(item.footprint.frontEdge.b))"
            if let zoneID = item.zoneID {
                line +=
                    "; it belongs to zone \"\(QuotedName.id(zoneID))\""
                    + (asksForZone ? ", so include a zone with that ID" : "")
            }
            return line
        }
        return lines.joined(separator: "\n")
    }

    private static func requirements(_ brief: DesignBrief) -> String {
        let zones = brief.requiredZones.map(\.rawValue).joined(separator: ", ")
        let kinds = brief.requiredKinds.map(\.rawValue).joined(separator: ", ")
        return [
            "- Zones: \(zones.isEmpty ? "none required" : zones). Include a zone with each of these purposes.",
            "- Item kinds: \(kinds.isEmpty ? "none required" : kinds). Include at least one item of each kind.",
            "- Give every item the zoneID of the zone it serves, or \"none\".",
        ].joined(separator: "\n")
    }

    private static let procedure = """
        1. Decide the zones, and choose each one's focal point: an opening, a fixed feature, a point on a wall or an \
        item that is not one of the zone's own seats (a layout whose zone faces its own seat is rejected; a sleeping \
        zone may name its bed).
        2. Place the anchor pieces first (sofa, bed, desk, dining table), sized from the table above, backed against \
        walls where the rules ask for it and facing their focal points.
        3. Place the dependent pieces: the coffee table in front of the sofa, nightstands at the head of the bed, \
        chairs at the desk or around the table, the rug under the grouping, lamps beside the seats, then lighting and \
        decor.
        4. Check each rule against your own coordinates before answering: work out each item's footprint corners from \
        its center, size and yaw, keep every hard rule, and move or resize anything that breaks one.
        """
}
