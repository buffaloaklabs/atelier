import AtelierCore
import Foundation

/// The window-coverings section of a designer prompt (decision 892): the room's windows and glazed doors in feet and
/// inches, its current coverings in words, and the profile's palette, materials and covering guidance when asked for.
public enum CoveringsPromptSection {
    public static let id = "coverings"
    public static let title = "Window coverings"

    /// The prompt section for `room` and `selection`.
    public static func section(room: Room, selection: PlaybookSelection?) -> PromptSection {
        PromptSection(id: id, title: title, body: body(room: room, selection: selection))
    }

    /// The prompt section for `room`, `brief` and `playbook`, selecting with `includeCoveringGuidance: true`.
    public static func section(
        room: Room, brief: DesignBrief, playbook: Playbook?, forIntent: Bool = false
    ) -> PromptSection {
        let selection = playbook.map {
            PlaybookSection.selection(for: brief, playbook: $0, forIntent: forIntent, includeCoveringGuidance: true)
        }
        return section(room: room, selection: selection)
    }

    /// The section's body: windows and glazed doors, current coverings, style guidance and how to answer.
    public static func body(room: Room, selection: PlaybookSelection?) -> String {
        var blocks: [String] = [
            """
            Propose a window covering for each listed window or glazed door you choose to cover, or type none to leave \
            an opening bare. Write every material and description in American English. Use mount onDoor only on a \
            glazed door or glazed closet door (never on a window), and length (sill, apron, floor) only on drapery. \
            Give colorHex as #RRGGBB when specifying a color. You may add a drapery over a shade, blind or sheer, on \
            the room side of it, where the style's guidance calls for layering: write drapery in overType and describe \
            it in the other over fields; leave them empty for a single layer.
            """
        ]

        let openings = room.openings.filter(\.canTakeCovering)
        var openingLines = ["Windows and glazed doors (dimensions in feet and inches):"]
        if openings.isEmpty {
            openingLines.append("- none (return an empty coverings list)")
        } else {
            openingLines += openings.map(openingLine)
        }
        blocks.append(openingLines.joined(separator: "\n"))

        var currentLines = ["Current coverings in the room:"]
        let current = room.coverings ?? []
        if current.isEmpty {
            currentLines.append("- none")
        } else {
            currentLines += current.map { entry in
                var words = CoveringWords.words(entry.covering, color: .hex)
                if let over = entry.over {
                    words += "; with a drapery over it: \(CoveringWords.words(over, color: .hex))"
                }
                return "- \(QuotedName.id(entry.openingID)): \(words)"
            }
        }
        blocks.append(currentLines.joined(separator: "\n"))

        if let styleBlock = styleText(selection: selection, constants: .standard, catalog: .standard) {
            blocks.append(styleBlock)
        }

        return blocks.joined(separator: "\n\n")
    }

    /// The covering guidance lines that `PlaybookSelection` selects and trims against its token budget.
    static func guidanceText(
        selection: PlaybookSelection, constants: RuleConstants, catalog: RuleCatalog
    ) -> String {
        let fill = PlaybookSelection.filler(constants: constants, catalog: catalog)
        var lines: [String] = []
        if !selection.coveringGuidance.isEmpty {
            lines.append("Covering guidance:")
            lines += selection.coveringGuidance.map { "- \(fill($0.text))" }
        }
        if let personal = selection.personal, let personalGuidance = personal.coveringGuidance,
            !personalGuidance.isEmpty
        {
            lines.append("Personal covering guidance (\(personal.title)):")
            lines += personalGuidance.map { "- \(fill($0.text))" }
        }
        return lines.joined(separator: "\n")
    }

    private static func styleText(
        selection: PlaybookSelection?, constants: RuleConstants, catalog: RuleCatalog
    ) -> String? {
        guard let selection else { return nil }
        var lines: [String] = []
        if let profile = selection.profile {
            lines.append("Style direction for coverings (\(profile.title)):")
            lines += paletteAndMaterials(of: profile)
        }
        let guidance = guidanceText(selection: selection, constants: constants, catalog: catalog)
        if !guidance.isEmpty {
            lines.append(guidance)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The profile's palette and materials, a line for each that it names.
    static func paletteAndMaterials(of profile: DesignProfile) -> [String] {
        var lines: [String] = []
        if !profile.palette.isEmpty {
            let colors = profile.palette.map { "\($0.name) (\($0.hex))" }.joined(separator: ", ")
            lines.append("- Palette: \(colors)")
        }
        if !profile.materials.isEmpty {
            lines.append("- Materials: \(profile.materials.joined(separator: ", "))")
        }
        return lines
    }

    private static func openingLine(_ opening: Opening) -> String {
        let kind: String
        switch opening.kind {
        case .window: kind = "window"
        case .door: kind = "glazed door"
        case .closetDoor: kind = "glazed closet door"
        case .passage: kind = "passage"
        }
        return "- \(QuotedName.id(opening.id)): \(kind) on \(QuotedName.id(opening.wallID)), "
            + "width \(Length.feetAndInches(opening.width)), "
            + "height \(Length.feetAndInches(opening.height)), "
            + "sill \(Length.feetAndInches(opening.sillHeight))"
    }
}
