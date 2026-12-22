import Foundation

/// A window covering in plain words for a prompt (decision 1261), never naming a catalog product.
public enum CoveringWords {
    /// How the covering's color is written, and with it the owner's typed text.
    public enum ColorStyle: Sendable {
        /// The color as `#RRGGBB` and the typed text as it is, trimmed: what the designer's window-coverings section
        /// prints (decision 892).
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
            case .hex: return trimmedNonEmpty(covering.description).map { "none (\($0))" } ?? "none"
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
            if let material = trimmedNonEmpty(covering.material) { parts.append(material) }
            if let color = covering.color { parts.append(hexString(color)) }
            if let description = trimmedNonEmpty(covering.description) { parts.append("\"\(description)\"") }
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

    /// Typed text cleaned and in double quotes, or `nil` when nothing is left of it.
    private static func quoted(_ text: String?) -> String? {
        guard let text else { return nil }
        let cleaned = QuotedName.clean(text)
        return cleaned.isEmpty ? nil : "\"\(cleaned)\""
    }
}
