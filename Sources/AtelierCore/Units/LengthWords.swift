import Foundation

/// A length as an owner says it in a request, read by Core so a model never measures (decision 1203).
public enum LengthWords {
    /// Meters, or nil. `Length.parse` first, then spelled numbers one to twelve, "a"/"an" and "half a" before a unit
    /// word (inch, inches, foot, feet, meter, meters, centimeter, centimeters).
    ///
    /// A trailing period is dropped (`8 in.`), and "and" between parts is skipped (`two feet and six inches`). Any word
    /// that is neither a number nor a unit, and any number above twelve spelled out, makes the text not a length.
    public static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let meters = Length.parse(trimmed) { return meters }

        let tokens = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map { token in
            String(token.reversed().drop { $0 == "." || $0 == "," }.reversed())
        }
        var parts: [String] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            if let unit = unitWords[token] {
                parts.append(unit)
            } else if let number = numberWords[token] {
                parts.append(String(number))
            } else if articles.contains(token), let next, unitWords[next] != nil {
                parts.append("1")
            } else if token == "half", let next, articles.contains(next), index + 2 < tokens.count,
                unitWords[tokens[index + 2]] != nil
            {
                parts.append("0.5")
                index += 1
            } else if token == "half", let next, unitWords[next] != nil {
                parts.append("0.5")
            } else if token == "and", !parts.isEmpty {
                // Between two parts, as in "two feet and six inches".
            } else if Double(token) != nil {
                parts.append(token)
            } else {
                return nil
            }
            index += 1
        }
        guard !parts.isEmpty else { return nil }
        return Length.parse(parts.joined(separator: " "))
    }

    /// "a bit", "a little", "slightly", "a touch", "a smidge": a move with no length.
    public static func isVague(_ text: String) -> Bool {
        let words = text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return vagueAmounts.contains(words)
    }

    /// Whether an owner's request states a number a length could come from: a digit, a spelled number, or "a", "an",
    /// "half", "couple" or "few" directly before a length unit ("a foot", "half a foot", "a couple of inches"). A model's
    /// length counts only when it does; without one the length is the model's own (decision 1203). The digits of an ID
    /// ("armchair-1") are not a number.
    public static func holdsNumber(_ request: String) -> Bool {
        numberPatterns.contains { pattern in
            request.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private static let numberPatterns = [
        #"(?<![\w])(?<![a-z]-)\d|[½¼¾⅓⅔⅛⅜⅝⅞]"#,
        #"\b(one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen"#
            + #"|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred)\b"#,
        #"\b(a|an|half|couple|few)[\s-]+(of\s+)?(an?\s+)?"#
            + #"(inch|inches|foot|feet|ft|yards?|meters?|centimeters?|cm|millimeters?|mm)\b"#,
    ]

    /// The vague amounts `isVague` reads: each means the default step.
    public static let vagueAmounts: Set<String> = [
        "a bit", "a little", "a little bit", "slightly", "a touch", "a smidge",
    ]

    private static let articles: Set<String> = ["a", "an"]

    private static let numberWords: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12,
    ]

    /// Each unit word, as `Length.parse` reads it.
    private static let unitWords: [String: String] = [
        "inch": "in", "inches": "in", "in": "in",
        "foot": "ft", "feet": "ft", "ft": "ft",
        "meter": "m", "meters": "m", "m": "m",
        "centimeter": "cm", "centimeters": "cm", "cm": "cm",
    ]
}
