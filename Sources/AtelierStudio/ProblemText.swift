import AtelierCore

/// Validation's and the importer's words as a person reads them (decision 1456). Those words are written for files and
/// logs, with lengths in meters; a view passes them through here as it shows them, and what is stored keeps the meters.
public enum ProblemText {
    /// A found room's warning as the import view shows it: its lengths in feet and inches, and a wall's start and end as
    /// the right and left ends the fields beside it name (`DoorText.fromWallStart`), with where one stands to read them
    /// (decision 1546). A possible passage's advice is a command-line option in meters, which the app leaves out.
    public static func warning(_ text: String) -> String {
        let feet = inFeet(text.components(separatedBy: " If it is an open archway").first ?? text)
        let words = wallEnds.reduce(feet) { $0.replacing($1.written, with: $1.shown) }
        guard words != feet else { return feet }
        return words + (words.hasSuffix(".") ? " " : ". ") + DoorText.wallSide
    }

    /// `text` with each rule's ID in it as the rule's name for people, in quotes: "“Door swing clear” fails, …". An ID
    /// that is one plain word ("containment", "alignment") reads as it is, and is left so that the word itself is never
    /// taken for the rule.
    public static func namingRules(_ text: String) -> String {
        text.replacing(#/[a-z]+(?:[A-Z][A-Za-z]*)+/#.wordBoundaryKind(.simple)) { match in
            RuleCatalog.displayNames[RuleID(rawValue: String(match.output))].map { "“\($0)”" } ?? String(match.output)
        }
    }

    /// The capture's words for a wall's ends, which name its corners in the order one walks the room. A found room's
    /// walls run counterclockwise, so a wall's start is on the right of someone inside facing it (decision 1436).
    private static let wallEnds: [(written: String, shown: String)] = [
        ("from the wall's start", "from the wall's right end"),
        (" from its start,", " from its right end,"),
        ("overhung the start of ", "overhung the right end of "),
        ("overhung the end of ", "overhung the left end of "),
        ("past the wall's start,", "past the wall's right end,"),
        ("past the wall's end,", "past the wall's left end,"),
        ("nearer the wall's start ", "nearer the wall's right end "),
        ("nearer the wall's end ", "nearer the wall's left end "),
    ]

    /// `text` with each length in meters, "1.93 m" standing as a word, in feet and inches; everything else as it is. A
    /// length that is not 0 but rounds to it, one under about 6 mm, reads "under ½″" (decision 1547).
    public static func inFeet(_ text: String) -> String {
        guard text.contains(" m") else { return text }
        let characters = Array(text)
        var words = ""
        var index = 0
        while index < characters.count {
            guard let end = numberEnd(in: characters, from: index) else {
                words.append(characters[index])
                index += 1
                continue
            }
            let number = String(characters[index..<end])
            if isMeters(in: characters, at: end), let meters = Double(number) {
                let feet = Length.feetAndInches(meters)
                words += meters != 0 && feet == Length.feetAndInches(0) ? "under ½″" : feet
                index = end + 2
            } else {
                words += number
                index = end
            }
        }
        return words
    }

    /// Where the number that starts at `start` ends; `nil` when none starts there, as inside "wall-2" or "1.2.3".
    private static func numberEnd(in characters: [Character], from start: Int) -> Int? {
        if start > 0, isPartOfWord(characters[start - 1]) || ".,-".contains(characters[start - 1]) { return nil }
        var end = characters[start] == "-" ? start + 1 : start
        let firstDigit = end
        while end < characters.count, isDigit(characters[end]) { end += 1 }
        guard end > firstDigit else { return nil }
        if end + 1 < characters.count, characters[end] == ".", isDigit(characters[end + 1]) {
            end += 1
            while end < characters.count, isDigit(characters[end]) { end += 1 }
        }
        return end
    }

    /// Whether " m" stands at `index` as a word of its own.
    private static func isMeters(in characters: [Character], at index: Int) -> Bool {
        guard index + 1 < characters.count, characters[index] == " ", characters[index + 1] == "m" else { return false }
        return index + 2 == characters.count || !isPartOfWord(characters[index + 2])
    }

    private static func isDigit(_ character: Character) -> Bool {
        ("0"..."9").contains(character)
    }

    /// A letter, or a digit, "²" included.
    private static func isPartOfWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
