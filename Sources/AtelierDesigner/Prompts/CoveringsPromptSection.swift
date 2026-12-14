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
                var words = coveringWords(entry.covering)
                if let over = entry.over { words += "; with a drapery over it: \(coveringWords(over))" }
                return "- \(entry.openingID): \(words)"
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
            if !profile.palette.isEmpty {
                let colors = profile.palette.map { "\($0.name) (\($0.hex))" }.joined(separator: ", ")
                lines.append("- Palette: \(colors)")
            }
            if !profile.materials.isEmpty {
                lines.append("- Materials: \(profile.materials.joined(separator: ", "))")
            }
        }
        let guidance = guidanceText(selection: selection, constants: constants, catalog: catalog)
        if !guidance.isEmpty {
            lines.append(guidance)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func openingLine(_ opening: Opening) -> String {
        let kind: String
        switch opening.kind {
        case .window: kind = "window"
        case .door: kind = "glazed door"
        case .closetDoor: kind = "glazed closet door"
        case .passage: kind = "passage"
        }
        return "- \(opening.id): \(kind) on \(opening.wallID), "
            + "width \(Length.feetAndInches(opening.width)), "
            + "height \(Length.feetAndInches(opening.height)), "
            + "sill \(Length.feetAndInches(opening.sillHeight))"
    }

    /// Plain-words summary of `covering`, never naming a catalog product.
    static func coveringWords(_ covering: WindowCovering) -> String {
        if covering.type == .none {
            if let description = trimmedNonEmpty(covering.description) {
                return "none (\(description))"
            }
            return "none"
        }
        var parts = [typeWords(covering.type)]
        if let opacity = covering.opacity {
            parts.append(opacityWords(opacity))
        }
        if let mount = covering.mount {
            parts.append(mountWords(mount))
        }
        if covering.type == .drapery, let length = covering.length {
            parts.append(lengthWords(length))
        }
        if let material = trimmedNonEmpty(covering.material) {
            parts.append(material)
        }
        if let color = covering.color {
            parts.append(hexString(color))
        }
        if let description = trimmedNonEmpty(covering.description) {
            parts.append("\"\(description)\"")
        }
        return parts.joined(separator: ", ")
    }

    private static func typeWords(_ type: CoveringType) -> String {
        switch type {
        case .honeycomb: "honeycomb"
        case .roller: "roller"
        case .woodBlind: "wood blind"
        case .sheerBlind: "sheer blind"
        case .roman: "Roman"
        case .drapery: "drapery"
        case .none: "none"
        }
    }

    private static func mountWords(_ mount: CoveringMount) -> String {
        switch mount {
        case .inside: "inside mount"
        case .outside: "outside mount"
        case .onDoor: "on door"
        }
    }

    private static func opacityWords(_ opacity: CoveringOpacity) -> String {
        switch opacity {
        case .sheer: "sheer"
        case .lightFiltering: "light filtering"
        case .roomDarkening: "room darkening"
        case .blackout: "blackout"
        }
    }

    private static func lengthWords(_ length: DraperyLength) -> String {
        switch length {
        case .sill: "sill length"
        case .apron: "apron length"
        case .floor: "floor length"
        }
    }

    private static func hexString(_ color: LabColor) -> String {
        let srgb = color.srgb
        let red = Int((min(1, max(0, srgb.red)) * 255).rounded())
        let green = Int((min(1, max(0, srgb.green)) * 255).rounded())
        let blue = Int((min(1, max(0, srgb.blue)) * 255).rounded())
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
