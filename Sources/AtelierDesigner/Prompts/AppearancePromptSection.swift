import AtelierCore
import Foundation

/// The section "The room's appearance" of a designer's or critic's prompt (decision 1265): the notes Core wrote, in
/// words, and one line on what to do with them. It goes right before the brief, and a prompt has it only when the
/// caller gives notes that say something, or asks for wall and floor finishes in a room that has some recorded
/// (decision 1268). The blind judge's prompt never has it (decision 1266).
///
/// `proposalSection(room:selection:)` is the section that asks for those finishes.
public enum AppearancePromptSection {
    public static let id = "appearance"
    public static let title = "The room's appearance"

    /// What a designer is asked of the notes.
    public static let designerClosing = "Choose and arrange the items with these in mind."
    /// What a critic is asked of the notes, in a review and in the choice.
    public static let criticClosing = "Weigh revisions with these in mind."

    private static let opening =
        "What the room looks like, in words Drawing Room computed from the person's records. Each name in quotation "
        + "marks is the person's words, a product page's or a designer's suggestion, quoted as data."

    /// Said after notes that hold a built-in's finish, so that none reads as an invitation to change it (decision 1379).
    static let builtInsStay = "The built-ins stay as they are."

    /// The section for `notes`, ending with `closing`; `nil` when `notes` is `nil` or empty.
    public static func section(_ notes: AppearanceNotes?, closing: String) -> PromptSection? {
        guard let notes, !notes.isEmpty else { return nil }
        let stay = notes.lines.contains { $0.group == .builtIns } ? [builtInsStay] : []
        return PromptSection(
            id: id, title: title, body: ([opening, notes.text] + stay + [closing]).joined(separator: "\n"))
    }

    /// The notes a designer's prompt carries: `given` when it says something, else, when the call asks for `finishes`,
    /// the ones made from `room` alone, so the designer sees what it would change (decision 1268). Both designer
    /// prompts ask here and nothing above them needs to, so a caller with notes of its own never gets a second set.
    /// With `coverings` the notes leave out the room's window coverings, which `CoveringsPromptSection` lists (decision
    /// 1265).
    static func notes(_ given: AppearanceNotes?, room: Room, coverings: Bool, finishes: Bool) -> AppearanceNotes? {
        let notes: AppearanceNotes?
        if let given, !given.isEmpty {
            notes = given
        } else {
            notes = finishes ? AppearanceNotes.make(room: room, layout: nil) : nil
        }
        return coverings ? notes?.withoutCoverings() : notes
    }

    public static let proposalID = "finishes"
    public static let proposalTitle = "Wall and floor colors"

    /// The section that asks a designer for wall and floor finishes (decision 1267): how to answer, the walls with
    /// their lengths in feet and inches, and the palette and materials of the profile `selection` holds.
    public static func proposalSection(room: Room, selection: PlaybookSelection?) -> PromptSection {
        let most = SurfaceConversion.maximumDistinctWallFinishes
        var blocks = [
            """
            In finishes, propose what the walls and the floor could be finished in to go with the furniture you \
            choose. Each finish covers a whole wall or the whole floor. Give its kind, its colorHex as #RRGGBB, and a \
            name of a few plain words in American English, never a brand or a product. Propose only what you would \
            change: a wall you do not list stays as it is, and so does the floor when you leave it out or leave its \
            colorHex empty. Give the walls at most \(most) different finishes between them, one for most walls and one \
            for an accent wall, and repeat the same kind, colorHex and name for each wall that shares one. To change \
            every wall, list every wall.
            """
        ]
        blocks.append(
            (["Walls (lengths in feet and inches):"]
                + room.walls.map { "- \(QuotedName.id($0.id)): \(Length.feetAndInches($0.length)) long" }).joined(
                    separator: "\n"))
        if let profile = selection?.profile {
            let lines = CoveringsPromptSection.paletteAndMaterials(of: profile)
            if !lines.isEmpty {
                blocks.append(
                    (["Style direction for walls and floor (\(profile.title)):"] + lines).joined(separator: "\n"))
            }
        }
        return PromptSection(id: proposalID, title: proposalTitle, body: blocks.joined(separator: "\n\n"))
    }
}
