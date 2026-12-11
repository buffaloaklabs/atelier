import Foundation

/// Which hand a piece is (decision 541): a sectional's chaise, a loveseat's arm. "Right-hand facing" means on the right
/// of a person facing the piece's front, as makers write it; mirroring across the piece's own left-right axis turns one
/// into the other.
public enum Handedness: String, Codable, Sendable, CaseIterable {
    case left
    case right

    /// The other hand.
    public var opposite: Handedness { self == .left ? .right : .left }

    /// "Left-hand" or "Right-hand".
    public var words: String { self == .left ? "Left-hand" : "Right-hand" }

    /// The hand `text` names, or `nil`. A hand word counts only when it is joined to a configuration word ("right
    /// hand facing", "left-arm facing", "right side chaise", "chaise on the left", "chaise left") or is a maker's
    /// abbreviation (LAF, LHF, RAF, RHF), so "only 2 left" and "right for small spaces" name no hand. Text naming both
    /// hands, or both "left and right", names none.
    public static func read(_ text: String) -> Handedness? {
        let words = String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " })
            .split(separator: " ")
            .joined(separator: " ")
        guard !words.isEmpty else { return nil }
        if words.firstMatch(of: #/\b(left (and|or) right|right (and|or) left)\b/#) != nil { return nil }
        var found: Set<Handedness> = []
        for hand in Handedness.allCases {
            let word = hand.rawValue
            let letter = word.prefix(1)
            let patterns = [
                "\\b\(word) (hand |arm |side )?(facing|chaise|side|arm)\\b",
                "\\b\(letter)(af|hf)\\b",
                "\\bchaise (on )?(the )?\(word)\\b",
            ]
            for pattern in patterns {
                if let regex = try? Regex(pattern), words.firstMatch(of: regex) != nil {
                    found.insert(hand)
                    break
                }
            }
        }
        return found.count == 1 ? found.first : nil
    }
}

/// What an option of a product's variant chooses.
public enum OptionRole: String, Codable, Sendable, CaseIterable {
    /// The shape: which hand, which pieces.
    case configuration
    /// The cover: fabric, leather, color.
    case fabric
    /// The legs' or base's finish.
    case legs
    /// A size: arm height, depth, length.
    case size
    case other
}

/// One option of the variant a person chose, as the page wrote it.
public struct SelectedOption: Codable, Sendable, Equatable {
    /// The option's name, when the page gave one ("Pick your legs", "Fabric").
    public var name: String?
    public var value: String
    public var role: OptionRole

    public init(name: String?, value: String, role: OptionRole) {
        self.name = name
        self.value = value
        self.role = role
    }
}

/// Where a selection's options were read from.
public enum SelectionSource: String, Codable, Sendable, CaseIterable {
    /// The JSON-LD variant the page's address names.
    case variant
    /// The line under the product's name that spells out the choice.
    case selectionLine
    /// The page's checked controls.
    case controls
    /// The address's own option parameters.
    case address
}

/// The variant a person chose on a product page before sending or reading it (decision 541): its options, its hand,
/// and the variant's SKU, GTIN, part number and address when the page's record names them. None of them is an
/// identifier of the product: another fabric of a model already cataloged is offered for recoloring (decision 553).
public struct ProductSelection: Codable, Sendable, Equatable {
    public var options: [SelectedOption]
    public var handedness: Handedness?
    public var variantSKU: String?
    public var variantURL: String?
    public var variantGTIN: String?
    public var variantMPN: String?
    public var sources: [SelectionSource]

    public init(
        options: [SelectedOption], handedness: Handedness?, variantSKU: String?, variantURL: String?,
        sources: [SelectionSource], variantGTIN: String? = nil, variantMPN: String? = nil
    ) {
        self.variantGTIN = variantGTIN
        self.variantMPN = variantMPN
        self.options = options
        self.handedness = handedness
        self.variantSKU = variantSKU
        self.variantURL = variantURL
        self.sources = sources
    }

    /// The first fabric option.
    public var fabric: SelectedOption? { options.first { $0.role == .fabric } }

    /// The first legs option.
    public var legs: SelectedOption? { options.first { $0.role == .legs } }

    /// The options' values joined by " · ", as pages write a selection.
    public var summary: String { options.map(\.value).joined(separator: " · ") }

    /// Problems with the selection, each with its JSON Pointer path under `path`.
    func check(at path: String, into issues: inout IssueList) {
        for (index, option) in options.enumerated()
        where option.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.add("\(path)/options/\(index)/value", "is empty")
        }
    }
}
