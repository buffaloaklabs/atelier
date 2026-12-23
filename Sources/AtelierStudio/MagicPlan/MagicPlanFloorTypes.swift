import AtelierCore
import Foundation

/// MagicPlan's floor types and the finish each becomes (decision 1385). In MagicPlan a floor type is a choice from a
/// list field a person's own form gives every room, so the list and its options are the owner's: `field(among:)` finds
/// the list, `Field.words` and `word(for:among:)` turn a room's stored value into the option's words, and
/// `finish(for:)` the words into a `SurfaceFinish`. The words are matched whole, lowercased; any the table does not
/// name are `other`, never guessed.
public enum MagicPlanFloorTypes {
    /// Lowercased word to kind.
    public static let table: [String: SurfaceKind] = [
        "hardwood": .wood, "decking": .wood, "tile": .tile, "concrete": .concrete, "carpet": .carpet,
    ]

    /// What the list is called in MagicPlan, compared without regard to case.
    static let fieldName = "Floor Type"

    /// A room's floor finish for MagicPlan's word: its kind and where it came from, with no color, since MagicPlan gives
    /// none. A word the table lacks is the finish's name too.
    public static func finish(for word: String) -> SurfaceFinish {
        let kind = table[word.lowercased()]
        return SurfaceFinish(
            kind: kind ?? .other, name: kind == nil ? word : nil, source: .imported(from: .magicPlan, value: word))
    }

    /// `text` on one line, each run of spaces and line breaks one space; `nil` when nothing is left.
    static func oneLine(_ text: String?) -> String? {
        let words = (text ?? "").components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// A list field of a form that MagicPlan shows for a room.
    struct Field: Sendable, Equatable {
        struct Option: Sendable, Equatable {
            /// What a room's `<value>` holds.
            var value: String
            var name: String?

            /// Its name, else its value.
            var word: String? { oneLine(name) ?? oneLine(value) }
        }

        /// The `key` of a room's `<value>`.
        var id: String
        var name: String?
        var options: [Option] = []

        var isNamedFloorType: Bool {
            oneLine(name)?.caseInsensitiveCompare(MagicPlanFloorTypes.fieldName) == .orderedSame
        }

        /// Each option's word by its value on one line, made once for all the rooms; the first of two options with one
        /// value counts.
        var words: [String: String] {
            Dictionary(
                options.compactMap { option in
                    guard let value = oneLine(option.value), let word = option.word.flatMap(cut) else { return nil }
                    return (value, word)
                }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// The word for a room's stored value: that of the option it matches in a field's `words`, else its own text, cut;
    /// `nil` for a value that is missing or blank.
    static func word(for value: String?, among words: [String: String]) -> String? {
        oneLine(value).flatMap { words[$0] ?? cut($0) }
    }

    /// At most `SurfaceFinish.maximumTextLength` characters, and four Unicode scalars for each, since one character can
    /// hold any number of combining marks.
    private static func cut(_ word: String) -> String? {
        let scalars = String(word.unicodeScalars.prefix(4 * SurfaceFinish.maximumTextLength))
        return oneLine(String(scalars.prefix(SurfaceFinish.maximumTextLength)))
    }

    /// The floor type's list among the rooms' list fields, in file order: the first named "Floor Type", else the only
    /// one when it offers a word the table names.
    static func field(among fields: [Field]) -> Field? {
        if let named = fields.first(where: \.isNamedFloorType) { return named }
        guard fields.count == 1, let only = fields.first,
            only.options.contains(where: { $0.word.map { table[$0.lowercased()] != nil } ?? false })
        else { return nil }
        return only
    }
}
