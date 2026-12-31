import AtelierCore
import Foundation

/// The words the inspector and the covering sheet show for window coverings (decision 888).
public enum CoveringText {
    /// How many of a catalog's products are listed: "1 product".
    public static func productCount(_ count: Int) -> String {
        count == 0 ? "No products match." : "\(count.formatted()) \(count == 1 ? "product" : "products")"
    }

    /// What tells products of one color apart: its opacity and how open its weave is, "Sheer, 3% open"; `nil` for neither.
    public static func light(_ entry: CoveringCatalogEntry) -> String? {
        let open = entry.construction?.openness.map {
            "\($0.formatted(.percent.precision(.fractionLength(0...1)))) open"
        }
        let parts = [entry.opacity.map(opacity), open].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Why a product taken from a catalog shows its color and not its swatch.
    public static func noSwatch(_ reason: String) -> String {
        "The product's swatch could not be used, so its color is shown. \(reason)"
    }

    /// A covering type in words: "Honeycomb", "Wood blind".
    public static func type(_ type: CoveringType) -> String {
        switch type {
        case .honeycomb: "Honeycomb"
        case .roller: "Roller"
        case .woodBlind: "Wood blind"
        case .sheerBlind: "Sheer blind"
        case .zebra: "Zebra"
        case .vertical: "Vertical blind"
        case .panel: "Sliding panels"
        case .roman: "Roman"
        case .drapery: "Drapery"
        case .none: "None"
        }
    }

    /// A mount in words for pickers: "Inside mount", "Outside mount", "On door".
    public static func mount(_ mount: CoveringMount) -> String {
        switch mount {
        case .inside: "Inside mount"
        case .outside: "Outside mount"
        case .onDoor: "On door"
        }
    }

    /// An opacity in words for pickers: "Sheer", "Light filtering", "Room darkening", "Blackout".
    public static func opacity(_ opacity: CoveringOpacity) -> String {
        switch opacity {
        case .sheer: "Sheer"
        case .lightFiltering: "Light filtering"
        case .roomDarkening: "Room darkening"
        case .blackout: "Blackout"
        }
    }

    /// A drapery length in words for pickers: "Sill length", "Apron length", "Floor length".
    public static func length(_ length: DraperyLength) -> String {
        switch length {
        case .sill: "Sill length"
        case .apron: "Apron length"
        case .floor: "Floor length"
        }
    }

    /// A covering beside its chip: `"Honeycomb, light filtering, inside mount · linen"`, `"None"`, or `"Not set"`.
    public static func chip(_ covering: WindowCovering?) -> String {
        guard let covering else { return "Not set" }
        if covering.type == .none { return type(.none) }

        var parts = [type(covering.type)]
        if let opacityValue = covering.opacity {
            parts.append(opacity(opacityValue).lowercased())
        }
        if let mountValue = covering.mount {
            parts.append(mount(mountValue).lowercased())
        }
        if covering.type == .drapery, let lengthValue = covering.length {
            parts.append(length(lengthValue).lowercased())
        }

        var segments = [parts.joined(separator: ", ")]
        if let material = trimmedNonEmpty(covering.material) {
            segments.append(material)
        }
        if let productName = trimmedNonEmpty(covering.product?.name) {
            segments.append(productName)
        }
        return segments.joined(separator: " · ")
    }

    /// A covering with the drapery over it: `chip(_:)`, then `"; under "` and the drapery's words, as in `"Roman, inside
    /// mount · linen; under warm white linen drapery, floor length"` (decision 903). Just `chip(_:)` without a drapery,
    /// or when the covering is `none`.
    public static func chip(_ covering: WindowCovering?, over: WindowCovering?) -> String {
        guard let over, let covering, covering.type != .none else { return chip(covering) }
        return "\(chip(covering)); under \(draperyPhrase(over))"
    }

    /// The drapery layer in words: its description as written, else its material, "drapery" and its length.
    static func draperyPhrase(_ over: WindowCovering) -> String {
        if let description = trimmedNonEmpty(over.description) { return description }
        var phrase = [trimmedNonEmpty(over.material), "drapery"].compactMap { $0 }.joined(separator: " ")
        if let lengthValue = over.length { phrase += ", \(length(lengthValue).lowercased())" }
        return phrase
    }

    /// A proposed covering: `"As the room"` when the layout proposes none, or `chip(_:)` with `"same as the room"` when
    /// it matches the room's covering for that opening.
    public static func proposed(_ covering: WindowCovering?, room: WindowCovering?) -> String {
        proposed(covering, over: nil, room: room, roomOver: nil)
    }

    /// `proposed(_:room:)` with the drapery over each: a proposal is the same as the room's when both layers match.
    public static func proposed(
        _ covering: WindowCovering?, over: WindowCovering?, room: WindowCovering?, roomOver: WindowCovering?
    ) -> String {
        guard let covering else { return "As the room" }
        let words = chip(covering, over: over)
        return covering == room && over == roomOver ? "\(words) · same as the room" : words
    }

    /// An opening's label and size in feet and inches: `"window-1 · 3′ 11″ × 4′ 6″"`.
    public static func openingTitle(_ opening: Opening) -> String {
        "\(opening.id) · \(Length.feetAndInches(opening.width)) × \(Length.feetAndInches(opening.height))"
    }

    /// An opening's dimensions in feet and inches for the sheet subtitle.
    public static func openingSubtitle(_ opening: Opening) -> String {
        let size = "\(Length.feetAndInches(opening.width)) × \(Length.feetAndInches(opening.height))"
        guard opening.kind == .window else { return size }
        return "\(size) · sill \(Length.feetAndInches(opening.sillHeight))"
    }

    /// The mounts allowed on `opening`: doors allow `onDoor`; windows only `inside` and `outside`.
    public static func allowedMounts(for opening: Opening) -> [CoveringMount] {
        opening.isDoor ? [.inside, .outside, .onDoor] : [.inside, .outside]
    }

    private static func trimmedNonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
