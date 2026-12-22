import Foundation

/// A length as an owner says it in a request, read by Core so a model never measures (decision 1203).
public enum LengthWords {
    /// Meters, or nil. `Length.parse` first, then spelled numbers one to twelve, "a"/"an" and "half a" before a unit
    /// word (inch, inches, foot, feet, meter, meters, centimeter, centimeters).
    ///
    /// A trailing period is dropped (`8 in.`), and "and" between parts is skipped (`two feet and six inches`). Any word
    /// that is neither a number nor a unit, and any number above twelve spelled out, makes the text not a length. "A
    /// couple of" is two; how much more ("another foot") is a step, not a length (`parseStep`).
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
            } else if articles.contains(token), next == "couple" {
                // "A couple", read by its next word.
            } else if token == "couple", let next {
                parts.append("2")
                if next == "of" { index += 1 }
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

    /// A move's length in meters, or nil: `parse`, with the words that say how much more dropped, so "another foot" and
    /// "a foot more" are a foot, "3 more inches" three inches and "another couple of inches" two. A size does not take
    /// these: "another foot wider" is not a foot wide.
    public static func parseStep(_ text: String) -> Double? {
        if let meters = parse(text) { return meters }
        var tokens = plainWords(text, dropping: ".,").filter {
            !moreWords.contains($0) && !wholeWords.contains($0)
        }
        if tokens.first == "another" {
            guard tokens.count > 1 else { return nil }
            if unitWords[tokens[1]] != nil || tokens[1] == "couple" { tokens[0] = "a" } else { tokens.removeFirst() }
        }
        return parse(tokens.joined(separator: " "))
    }

    /// "a bit", "a little", "slightly", "a touch", "a smidge", "a few inches", each with "more" or "further" or without,
    /// and either word alone: a move with no length.
    public static func isVague(_ text: String) -> Bool {
        let all = plainWords(text, dropping: ".,;:!?")
        let words = all.filter { !moreWords.contains($0) }.joined(separator: " ")
        if words.isEmpty { return !all.isEmpty }
        return vagueAmounts.contains(words) || matches(words, "^\(fewUnits)$")
    }

    /// Whether an owner's request says a vague amount: "Move the sofa a bit left", "a few more inches".
    public static func saysVagueAmount(_ request: String) -> Bool {
        let words = " " + plainWords(request, dropping: ".,;:!?").joined(separator: " ") + " "
        return vagueAmounts.contains { words.contains(" \($0) ") } || matches(words, #"\b"# + fewUnits)
    }

    /// Whether an owner's request states a number a length could come from: a digit, a spelled number, or "a", "an",
    /// "another", "one", "half" or "couple" before a length unit ("a foot", "one more foot", "a couple of inches"). A
    /// model's length counts only when it does; without one the length is the model's own (decision 1203). "A few" is no
    /// number, nor are the digits of an ID ("armchair-1") or "one" with no unit ("the round one").
    public static func holdsNumber(_ request: String) -> Bool {
        [digits, spelledNumbers, wordLength].contains { matches(request, $0) }
    }

    /// Whether an owner's request states a length: a number with its unit ("2 feet", "8′", "3 more inches", "another
    /// foot", "the 6-foot sofa").
    public static func statesLength(_ request: String) -> Bool {
        [digitLength, spelledLength, wordLength].contains { matches(request, $0) }
    }

    /// Whether the clause of `request` that holds `length` says how much to add to a size, not the size: "a foot wider",
    /// "another foot", "wider by a foot". With `length` in no clause as written, whether any clause does.
    public static func addsToASize(_ request: String, length: String) -> Bool {
        let marked = request.replacingOccurrences(
            of: #"[,;]|\.(?=\s|$)|\band\b"#, with: "\n", options: [.regularExpression, .caseInsensitive])
        let clauses = marked.split(separator: "\n").map(String.init)
        let holding = clauses.filter { $0.range(of: length, options: .caseInsensitive) != nil }
        return (holding.isEmpty ? clauses : holding).contains { clause in
            [
                #"(?:(?:\b|(?<=\d))(?:"# + unitWord + #"|in\b|m\b)|['"′″’”])\s*"# + comparative,
                #"\b(?:another|extra|additional)\s+"# + amount + unitWord,
                #"\bmore\s+"# + unitWord,
                comparative + #".*\bby\s+"# + amount + unitWord,
            ].contains { matches(clause, $0) }
        }
    }

    /// `request` without the lengths that describe an item, "the 6-foot sofa", which say nothing of how far it moves:
    /// a hyphenated length before a word that is no direction and no word for a move.
    public static func withoutItemSizes(_ request: String) -> String {
        request.replacingOccurrences(
            of: #"(?:\b\d[\d./]*|"# + spelledNumber + #"|\bone)-"# + unitWord
                + #"(?=\s+(?!(?:left|right|forward|back|backward|toward|towards|away|closer|to|from|up|down"#
                + #"|nudge|move|shift|step|further|farther|more)\b)[a-z])"#,
            with: "", options: [.regularExpression, .caseInsensitive])
    }

    /// Whether a request names an edit of its own ("Move the lamp left"), so it is more than the answer to a question
    /// ("armchair-2", "the left one", "2 feet").
    public static func namesAnEdit(_ request: String) -> Bool {
        matches(
            request,
            #"\b(?:move|shift|slide|push|pull|nudge|scoot|bring|put|turn|rotate|face|make|resize|swap|replace|add"#
                + #"|remove|delete|lock|unlock|try|set|change|restyle|rearrange)\b"#)
    }

    /// Whether a request asks for what the last one did again: "do the same", "same for the lamp", "again", "just as
    /// far". "The same wall" and "the same distance from the wall" are not that.
    public static func asksForTheSame(_ request: String) -> Bool {
        [
            #"\bdo\s+(?:exactly\s+|just\s+)?(?:the\s+same|same|that|it)\b"#,
            #"\bsame\s+(?:again|thing|move|way|distance|amount)\b(?!\s+from)"#,
            #"\bsame\s+(?:for|with|to|as\s+(?:before|last))\b"#,
            #"\bsame\s*(?:[.!?,;]|$)"#,
            #"\b(?:again|ditto|likewise|once\s+more|one\s+more\s+time)\b"#,
            #"\bjust\s+as\s+(?:far|much)\b"#,
            #"\brepeat\s+(?:that|it|the\s+(?:last\s+)?move)\b"#,
        ].contains { matches(request, $0) }
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// `text`'s words lowercased, each without the characters of `ends` at its ends.
    private static func plainWords(_ text: String, dropping ends: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ends)) }
            .filter { !$0.isEmpty }
    }

    /// The words that say a length is how much more.
    private static let moreWords: Set<String> = ["more", "further", "farther", "extra", "additional"]
    /// The words that only stress a length: "a full foot".
    private static let wholeWords: Set<String> = ["full", "whole", "good"]

    private static let digits = #"(?<![\w])(?<![a-z]-)\d|[½¼¾⅓⅔⅛⅜⅝⅞]"#
    /// Without "one", which is as often a pronoun: `wordLength` reads it before a unit.
    private static let spelledNumber =
        #"\b(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen"#
        + #"|seventeen|eighteen|nineteen|twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred)"#
    private static let spelledNumbers = spelledNumber + #"\b"#
    /// The units spelled out or unmistakable; no boundary before, since "2ft" has none.
    private static let unitWord =
        #"(?:inch|inches|foot|feet|ft|yards?|meters?|centimeters?|cm|millimeters?|mm)\b"#
    /// A digit's inch mark that does not close a quoted name, as in "armchair 2".
    private static let quoteMark = #"(?:['′’]|["″”](?<!(?:^|\s)["“][^"“”]{0,60}["”]))"#
    private static let digitLength =
        #"(?:(?<![\w.])(?<![a-z]-)\d[\d./]*\s*[½¼¾⅓⅔⅛⅜⅝⅞]?|[½¼¾⅓⅔⅛⅜⅝⅞])[\s-]*(?:(?:more|extra|additional)\s+)?(?:"#
        + unitWord + "|" + quoteMark
        + #"|m\b|in\b(?!\s+(?:front|the|a|an|my|this|that|between|place)\b))"#
    private static let spelledLength = spelledNumber + #"[\s-]+(?:(?:more|extra|additional)\s+)?"# + unitWord
    private static let wordLength =
        #"\b(?:a|an|another|one|half|couple)[\s-]+"#
        + #"(?:(?:of|a|an|half|couple|more|extra|additional|full|whole|good)[\s-]+)*"# + unitWord
    private static let fewUnits =
        #"(?:a\s+few|few|several|some)\s+(?:more\s+)?"# + unitWord
    /// The number before a unit, if any.
    private static let amount =
        #"(?:(?:\d[\d./]*|a|an|one|half|couple|of|"# + spelledNumber + #")[\s-]*)*"#
    private static let comparative =
        #"\b(?:more|wider|deeper|taller|higher|longer|larger|bigger|narrower|shallower|shorter|lower|smaller)\b"#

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
