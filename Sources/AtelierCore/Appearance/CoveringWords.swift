import Foundation

/// A window covering in plain words for a prompt (decision 1261). It never reads the catalog product; a material may still be a cloth's
/// name, as the owner, the window board or a catalog wrote it.
public enum CoveringWords {
    /// How the covering's color is written, and with it the owner's typed text.
    public enum ColorStyle: Sendable {
        /// The color as `#RRGGBB` and the typed text as it is, trimmed and on one line: what the designer's
        /// window-coverings section prints (decision 892).
        case hex
        /// The color in `ColorWords`' words, and the typed material and description cleaned by `QuotedName` and in
        /// double quotes (decision 1071).
        case words
    }

    /// `covering` in words: "drapery, light filtering, outside mount, floor length", then its material, color and
    /// description, each only when it records one.
    public static func words(_ covering: WindowCovering, color: ColorStyle) -> String {
        if covering.type == .none {
            switch color {
            case .hex: return typed(covering.description).map { "none (\($0))" } ?? "none"
            case .words: return quoted(covering.description).map { "none (\($0))" } ?? "none"
            }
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
        switch color {
        case .hex:
            if let material = typed(covering.material) { parts.append(material) }
            if let color = covering.color { parts.append(hexString(color)) }
            if let description = typed(covering.description) { parts.append("\"\(description)\"") }
        case .words:
            if let material = quoted(covering.material) { parts.append(material) }
            if let color = covering.color { parts.append(ColorWords.describe(color)) }
            if let description = quoted(covering.description) { parts.append(description) }
        }
        return parts.joined(separator: ", ")
    }

    private static func typeWords(_ type: CoveringType) -> String {
        switch type {
        case .honeycomb: "honeycomb"
        case .roller: "roller"
        case .woodBlind: "wood blind"
        case .sheerBlind: "sheer blind"
        case .zebra: "zebra shade"
        case .vertical: "vertical blind"
        case .panel: "sliding panels"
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

    /// Typed text trimmed, each run of line breaks and control characters in it one space, so that it cannot start a
    /// line of the prompt; every other character is as typed. `nil` when nothing is left of it.
    private static func typed(_ text: String?) -> String? {
        guard let text else { return nil }
        var line = String.UnicodeScalarView()
        var isInRun = false
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator:
                if !isInRun { line.append(" ") }
                isInRun = true
            default:
                line.append(scalar)
                isInRun = false
            }
        }
        let trimmed = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Typed text cleaned and in double quotes, or `nil` when nothing is left of it.
    static func quoted(_ text: String?) -> String? {
        guard let text else { return nil }
        let cleaned = QuotedName.clean(text)
        return cleaned.isEmpty ? nil : "\"\(cleaned)\""
    }
}
