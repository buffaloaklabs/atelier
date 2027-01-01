import AtelierCore
import Foundation
import FoundationModels

/// The prompts of the critique loop (spec section 8): a review of one candidate layout, and the choice among them.
///
/// Both carry the room as `RoomDescriber` describes it, the person's kept items, the brief, the playbook's sections
/// (`PlaybookSection`) and the comparison table (`CandidateComparison`). A review adds the one candidate under review:
/// its placement as Core stores it, its rule report as `ReportFormatter` prints it for a model (in meters), and what
/// became of its last revisions; a choice adds each candidate's last rationale. Every number in them is Core's.
public enum CritiquePrompt {
    /// The candidate a review is about.
    public struct Candidate: Sendable {
        public var id: String
        /// The candidate as it stands, validated in the room.
        public var layout: Layout
        /// The full report under its profile on what the critic is shown of it (`ClosetItemsNote`).
        public var report: RuleReport
        /// What became of each revision the last review proposed, one line each; empty in round 1.
        public var feedback: [String]

        public init(id: String, layout: Layout, report: RuleReport, feedback: [String] = []) {
            self.id = id
            self.layout = layout
            self.report = report
            self.feedback = feedback
        }
    }

    /// The instructions every critique call carries: the critic's role, the language, that the rules measure every
    /// number, and the coordinate conventions.
    public static let instructions = """
        You are an interior designer reviewing furniture layouts for one room, for the person described in the brief. \
        Write every rationale in American English.

        You do not measure. Every number about a layout comes from the design rules, which measure each candidate and \
        each revision you propose: the comparison table and the rule report give those numbers. The walls, openings \
        and fixed features are fixed.

        \(Conventions.promptText)
        """

    /// The sentence added after a review's prompt when the candidate's plan is attached.
    public static let imageNote =
        "The attached image is the plan of the candidate under review, seen from above, with the same IDs."

    /// The instructions and prompt for one review of `candidate`, with `comparison` the table of every candidate and
    /// `selection` the playbook's part for the candidate's profile (`nil` for none). `allowAdds` tells the critic it
    /// may also add an item (decision 1217); without it the text is what it was before a critic could. `appearance` is
    /// the room's appearance as this candidate would have it (decision 1265); `nil` or empty adds nothing.
    public static func review(
        room: Room, brief: DesignBrief, candidate: Candidate, comparison: String, selection: PlaybookSelection?,
        keptPieces: [String: KeptPieceStyle] = [:], allowAdds: Bool = false, appearance: AppearanceNotes? = nil
    ) -> (instructions: String, prompt: String) {
        var sections = shared(
            room: room, brief: brief, comparison: comparison, selection: selection, candidateID: candidate.id,
            keptPieces: keptPieces, appearance: appearance)
        let shown = ClosetItemsNote.shown(candidate.layout, in: room)
        sections.append(
            PromptSection(
                id: "candidate", title: "Candidate \(candidate.id)",
                body:
                    "This review is of candidate \(candidate.id) alone. Its placement, as the design rules read it:\n\n"
                    + "```json\n\(placement(shown.layout))\n```"
                    + (shown.note.map { "\n\n" + $0 } ?? "")))
        sections.append(
            PromptSection(
                id: "report", title: "Rule report on candidate \(candidate.id)",
                body: ReportFormatter.text(
                    candidate.report, room: room, layout: shown.layout, verbose: false, units: .meters
                )
                .trimmingCharacters(in: .newlines)))
        if !candidate.feedback.isEmpty {
            sections.append(
                PromptSection(
                    id: "feedback", title: "What became of your last revisions",
                    body: "Your last review of this candidate proposed revisions. Each was applied or refused as "
                        + "follows; correct a refused one if it is still wanted.\n"
                        + candidate.feedback.map { "- \(QuotedName.line($0))" }.joined(separator: "\n")))
        }
        sections.append(
            PromptSection(
                id: "procedure", title: "How to review",
                body: reviewProcedure(room, profile: selection?.profile, allowAdds: allowAdds)))
        return (instructions, PromptSection.render(sections))
    }

    /// The instructions and prompt for the choice among the candidates: `comparison` is the table of every candidate,
    /// `rationales` each candidate's last review rationale by ID in the table's order, and `selection` the playbook's
    /// part for the brief (`nil` for none). `allowAdds` says that the reviews could add items. `appearance` is the
    /// room's own, with no candidate's proposals, so the choice is not shown one candidate's palette over another's
    /// (decision 1265); `nil` or empty adds nothing.
    public static func choice(
        room: Room, brief: DesignBrief, comparison: String, rationales: [(id: String, rationale: String)],
        selection: PlaybookSelection?, keptPieces: [String: KeptPieceStyle] = [:], allowAdds: Bool = false,
        appearance: AppearanceNotes? = nil
    ) -> (instructions: String, prompt: String) {
        var sections = shared(
            room: room, brief: brief, comparison: comparison, selection: selection, candidateID: nil,
            keptPieces: keptPieces, appearance: appearance)
        let lines = rationales.map { "- \($0.id): \($0.rationale.isEmpty ? "(no review)" : $0.rationale)" }
        sections.append(
            PromptSection(
                id: "rationales", title: "Your last review of each candidate", body: lines.joined(separator: "\n")))
        sections.append(
            PromptSection(id: "procedure", title: "How to choose", body: choiceProcedure(allowAdds: allowAdds)))
        return (instructions, PromptSection.render(sections))
    }

    /// The candidate's layout as `ContractCoding.encoder` writes it, without the finishes and coverings it proposes
    /// (decisions 765 and 885): the critic learns of them only from a review's appearance notes, in words, when they
    /// are asked for (decision 1266). Nor does it hold the owner's ignored findings, whose notes are not for a model:
    /// the table and the report name them (decision 1410), or the seat heights, which no
    /// prompt explains (decision 1874).
    static func placement(_ layout: Layout) -> String {
        let shown = layout.withoutProposals().withoutIgnoredFindings().withoutSeatHeights()
        guard let data = try? ContractCoding.encoder.encode(shown)
        else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The sections a review and a choice share, in order: `room`, `kept` (only when the brief keeps items),
    /// `keptStyles` (each kept item with a note in `keptPieces`, or with no kept items every noted item by ID; decision
    /// 1065), `appearance` (only when `appearance` has notes; decision 1265), `brief`, the playbook's sections for
    /// `selection`, and `comparison`. In a review of `candidateID`, the profile section opens by saying the candidate
    /// was made under it, where a planner's prompt says the person asked for it.
    private static func shared(
        room: Room, brief: DesignBrief, comparison: String, selection: PlaybookSelection?, candidateID: String?,
        keptPieces: [String: KeptPieceStyle], appearance: AppearanceNotes?
    ) -> [PromptSection] {
        var sections = [PromptSection(id: "room", title: "The room", body: RoomDescriber.describe(room))]
        if let about = RoomAboutSection.section(room) { sections.append(about) }
        // A review's candidate section carries the note on the items it does not show, so it is given once.
        let shown = ClosetItemsNote.shown(brief.keptItems, in: room)
        let list =
            shown.items.isEmpty
            ? nil
            : "These items are the person's own and are locked in every candidate: no revision may move, "
                + "turn or remove one. Design around them.\n"
                + DirectLayoutPrompt.keptLines(shown.items, asksForZone: false)
        if let section = DirectLayoutPrompt.keptSection(list, note: candidateID == nil ? shown.note : nil) {
            sections.append(section)
        }
        // The studio's critique keeps no items in its brief; the candidates' locked pieces are named by ID instead.
        let order = brief.keptItems.isEmpty ? keptPieces.keys.sorted() : shown.items.map(\.id)
        if let styles = DirectLayoutPrompt.keptStyles(
            order, notes: keptPieces, closing: "Favor revisions that go with these pieces.")
        {
            sections.append(styles)
        }
        if let looks = AppearancePromptSection.section(
            appearance, closing: AppearancePromptSection.criticClosing)
        {
            sections.append(looks)
        }
        sections.append(PromptSection(id: "brief", title: "The brief", body: brief.text))
        if let selection {
            sections += PlaybookSection.sections(selection, constants: .standard, catalog: .standard).map { section in
                guard section.id == "profile", let candidateID,
                    section.body.hasPrefix(PlaybookSection.profileOpening)
                else { return section }
                var section = section
                section.body =
                    "Candidate \(candidateID) was made under this design direction."
                    + section.body.dropFirst(PlaybookSection.profileOpening.count)
                return section
            }
        }
        sections.append(
            PromptSection(
                id: "comparison", title: "The candidates compared",
                body: comparisonIntroduction + "\n\n```\n" + comparison.trimmingCharacters(in: .newlines) + "\n```"))
        return sections
    }

    static let comparisonIntroduction = """
        One line per candidate, every number measured by the design rules. valid is INVALID when a hard rule fails. \
        soft is the soft score from 0 to 1 under the candidate's design profile; plain is the same score with no \
        profile, which sets candidates made under different profiles on one scale. fit is the share of the profile's \
        targets the candidate meets (- when it has none). Then the three soft rules with the lowest scores, the rules \
        some of whose findings give way to the profile (deferred), and the number of items.
        """

    /// The yaws a rotation may land on, in words: the room's directions; under a profile that allows angled furniture,
    /// also the profile's steps (`ProfileYaws.steps(in:)`) for floor furniture with a front
    /// (`ProfileYaws.gainsExtraYaws`), and the yaw that faces a seat's zone's focal point.
    static func yawsText(_ room: Room, profile: DesignProfile?) -> String {
        let directions = RoomDirections(room).yaws
        let roomYaws = directions.map(PromptFormat.degrees).joined(separator: ", ")
        guard profile?.allowsAngledFurniture == true, let prepared = try? PreparedRoom(room) else {
            return "one of the room's directions (\(roomYaws))"
        }
        var all = directions
        for step in ProfileYaws.steps(in: prepared)
        where all.allSatisfy({
            let turn = abs(($0 - step).truncatingRemainder(dividingBy: 360))
            return min(turn, 360 - turn) > RoomDirections.mergeTolerance + 1e-9
        }) {
            all.append(step)
        }
        let profileYaws = all.sorted().map(PromptFormat.degrees).joined(separator: ", ")
        return "for floor furniture with a front, under this candidate's profile, one of \(profileYaws), or the yaw "
            + "that turns a seat to face its zone's focal point; for anything else (a rug, a plant, a lamp, an item on "
            + "a surface or a wall), one of the room's directions (\(roomYaws))"
    }

    private static func reviewProcedure(_ room: Room, profile: DesignProfile?, allowAdds: Bool) -> String {
        let floor = PromptFormat.percent(RepairOptions.standard.softScoreFloor)
        let rugs =
            profile?.allowsRugsOffDirections == true
            ? " Under this candidate's profile a rug may take any yaw." : ""
        let revisions =
            allowAdds
            ? """
            Each one moves an item (a new footprint center, x and z), rotates it (a new yaw), removes it, or adds a \
            new one. A move, rotation or removal names the item by its ID in the placement above, and each item may be \
            moved once and rotated once. An add names a kind of furniture and a zone of the placement above by its \
            ID, never a size or a position: the design rules choose the size and find the place, in the layout the \
            revisions before it leave, and an add that fits nowhere without breaking a hard rule is refused. Add only \
            what the brief or the report shows is missing. No revision may swap or resize an item, and none may name \
            a kept item: a locked item is never changed.
            """
            : """
            Each one moves an item (a new footprint center, x and z), rotates it (a new yaw) or removes it, and names \
            the item by its ID in the placement above. Each item may be moved once and rotated once. No revision may \
            add, swap or resize an item, and none may name a kept item: a locked item is never changed.
            """
        return """
            1. Read the brief, the playbook and the profile, then the candidate's rule report: hard failures first, \
            then the soft rules that lost the most score.
            2. Decide whether the candidate needs changes. If it does not, answer keep true with no revisions: that \
            means no change is wanted, and any revisions given with keep true are ignored.
            3. Otherwise answer keep false and list the revisions, applied in order. \(revisions)
            4. A rotation must land on a yaw the item may take: \(yawsText(room, profile: profile)).\(rugs) A move \
            must keep the item's center inside the room.
            5. Each revision is applied, then repair clears any hard failure the revisions cause by the nearest \
            moves, then the design rules measure the result. A revision that names an unknown or locked item, puts \
            an item's center outside the room or turns it to a yaw it may not take is refused, and the rest still \
            apply. The revised layout replaces the candidate only when it passes every hard rule and keeps at least \
            \(floor) of its plain score; otherwise the candidate stays as it was. Your next review says what was \
            refused and why, and the new scores.
            6. Removing an item removes what rests on it, such as a lamp on its table, and a layout whose zone faces \
            an item removed this way is rejected. Moving an item carries what rests on it, but a lamp moved on its own \
            keeps its height, so moving it off its table leaves it in the air unless repair can set it on the piece \
            under it. Rotating a wall-mounted item can take it off its wall.
            7. Do not measure: take every number from the report and the table.
            """
    }

    private static func choiceProcedure(allowAdds: Bool) -> String {
        choiceProcedure + (allowAdds ? "\n4. The table's number of items counts any your reviews added." : "")
    }

    private static let choiceProcedure = """
        1. Choose the one candidate that best serves the person in the brief, judged by the brief, the playbook and \
        the table. A candidate marked INVALID breaks a hard rule.
        2. Compare candidates made under different profiles by plain, the score with no profile, as well as by soft \
        and fit.
        3. Answer with the candidate's ID exactly as the table gives it, and say why in two or three sentences.
        """
}

extension CritiquePrompt {
    /// Everything a critique call tells the model that depends on no case: the instructions, the image note, the
    /// comparison table's introduction, the choice's procedure and the two answer formats' schemas. An eval run of the
    /// critique (`atelier eval critique`) stores it, with its digest, so runs made with different prompts can be told
    /// apart. With `allowAdds`, the review's schema and the choice's procedure are those of a critic that may add.
    public static func templateText(allowAdds: Bool = false) -> String {
        "=== instructions ===\n\(instructions)\n=== image note ===\n\(imageNote)\n"
            + "=== comparison ===\n\(comparisonIntroduction)\n"
            + "=== choice procedure ===\n\(choiceProcedure(allowAdds: allowAdds))\n"
            + "=== review schema ===\n"
            + (allowAdds ? schemaText(CandidateReviewWithAdds.self) : schemaText(CandidateReview.self)) + "\n"
            + "=== choice schema ===\n\(schemaText(CandidateChoice.self))\n"
    }

    /// What every critique call of one case shares, as an eval run stores it: the choice's prompt with no candidate
    /// in its table and no rationale (the room, the kept items, the brief and the playbook's selection for the brief's
    /// room type with no profile), and the review procedure with no profile. Each round's prompts add the candidates,
    /// which come from the source run, so a case's text and the source run together fix every prompt the loop sends.
    public static func caseText(
        room: Room, brief: DesignBrief, playbook: Playbook?, allowAdds: Bool = false,
        appearance: AppearanceNotes? = nil
    ) -> String {
        let selection = CritiqueLoop.selection(brief: brief, profile: nil, playbook: playbook)
        let (instructions, prompt) = choice(
            room: room, brief: brief, comparison: "", rationales: [], selection: selection,
            allowAdds: allowAdds, appearance: appearance)
        return "=== instructions ===\n\(instructions)\n=== choice prompt without candidates ===\n\(prompt)\n"
            + "=== review procedure ===\n\(reviewProcedure(room, profile: nil, allowAdds: allowAdds))\n"
            + (appearance == nil
                ? ""
                : "=== review appearance ===\n"
                    + "Each review describes the room's appearance as its candidate would have it.\n")
    }

    /// `type`'s generation schema with sorted keys, as `DirectLayoutPrompt.schemaText` writes its own.
    private static func schemaText<Answer: Generable>(_ type: Answer.Type) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(Answer.generationSchema) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
