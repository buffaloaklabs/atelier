import AtelierCore

/// Validation's and the importer's words as a person reads them (decision 1456). Those words are written for files and
/// logs, with lengths in meters; a view passes them through here as it shows them, and what is stored keeps the meters.
public enum ProblemText {
    /// `text` with each length in meters, "1.93 m" standing as a word, in feet and inches; everything else as it is.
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
                words += Length.feetAndInches(meters)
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
