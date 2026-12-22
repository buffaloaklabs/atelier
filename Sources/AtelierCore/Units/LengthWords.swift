import Foundation

/// How much a request adds to each dimension of an item, in meters, negative to take away.
public struct SizeChange: Sendable, Equatable {
    public var width: Double?
    public var depth: Double?
    public var height: Double?

    public init(width: Double? = nil, depth: Double? = nil, height: Double? = nil) {
        self.width = width
        self.depth = depth
        self.height = height
    }
}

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
    /// "another foot", "wider by a foot", "6 inches off the width". With `length` in no clause as written, or empty,
    /// whether any clause does.
    public static func addsToASize(_ request: String, length: String = "") -> Bool {
        let clauses = clauses(of: request)
        let holding = clauses.filter { $0.range(of: length, options: .caseInsensitive) != nil }
        return (holding.isEmpty ? clauses : holding).contains { clause in
            switch sizeReading(clause) {
            case .change, .unclearChange: true
            case .length, .side, .other: false
            }
        }
    }

    /// Whether `request` states a length about an item's size, or about nothing Core can tell: one in a clause that is
    /// no move, turn, swap or add.
    public static func statesASize(_ request: String) -> Bool {
        clauses(of: request).contains { clause in
            switch sizeReading(clause) {
            case .change, .unclearChange, .length: true
            case .side, .other: false
            }
        }
    }

    /// How many clauses of `request` speak of an item's size, with a length or with a side alone ("the rug smaller").
    public static func sizeClauseCount(_ request: String) -> Int {
        clauses(of: request).count { clause in
            if case .other = sizeReading(clause) { return !isSwap(clause) && matches(clause, comparative) }
            return true
        }
    }

    /// Whether a swap or an add in `request` states a length: "swap it for one 6 inches narrower".
    public static func swapOrAddStatesLength(_ request: String) -> Bool {
        clauses(of: request).contains { clause in
            (isSwap(clause) || matches(clause, #"\badd\b"#)) && sideChange(clause) == nil && statesLength(clause)
                || isSwap(clause) && statesLength(clause)
        }
    }

    /// How much `request` adds to an item's sides: "6 inches narrower and 3 inches deeper", "wider by a foot", "take 6
    /// inches off the width". Nil unless every length about a size is on one side Core can tell, each side once:
    /// "longer", "shorter" and "bigger" name none, and neither does "another foot".
    public static func sizeChange(in request: String) -> SizeChange? {
        var change = SizeChange()
        for clause in clauses(of: request) {
            switch sizeReading(clause) {
            case .other: continue
            case .unclearChange, .length, .side: return nil
            case .change(let side, let meters):
                guard change[keyPath: side] == nil else { return nil }
                change[keyPath: side] = meters
            }
        }
        return change == SizeChange() ? nil : change
    }

    /// What one clause says of an item's size.
    private enum SizeReading {
        /// Meters added to one side.
        case change(WritableKeyPath<SizeChange, Double?>, Double)
        /// A length added to or taken from a size, with no one side named.
        case unclearChange
        /// Another length: the size itself, or one Core cannot place.
        case length
        /// A comparative with no length and no edit of its own: "and deeper".
        case side
        /// Nothing about a size: no length, or the length of a move, a swap or an add.
        case other
    }

    private static func sizeReading(_ clause: String) -> SizeReading {
        if isSwap(clause) { return .other }
        if let (side, meters) = sideChange(clause) { return .change(side, meters) }
        guard statesLength(clause) || !lengthRuns(clause).isEmpty else {
            return matches(clause, comparative) && !namesAnEdit(clause) ? .side : .other
        }
        if matches(clause, sizeChangePattern) { return .unclearChange }
        if matches(clause, otherEditPattern) { return .other }
        return matches(clause, addedLengthPattern) ? .unclearChange : .length
    }

    private static func isSwap(_ clause: String) -> Bool {
        matches(clause, #"\b(?:swap|replace|exchange|trade)\b"#)
    }

    /// The parts of `request` that each say one thing, without the lengths that describe an item. "One foot and six
    /// inches" stays in one.
    private static func clauses(of request: String) -> [String] {
        withoutItemSizes(request)
            .replacingOccurrences(
                of: #"((?:\b|(?<=\d))(?:foot|feet|ft)|['′’])\s+and\s+(?="# + number
                    + #"[\s-]*(?:inch|inches|in|["″”])(?![a-z]))"#,
                with: "$1 ", options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(
                of: #"[,;\n]|\.(?=\s|$)|\b(?:and|then|but|while)\b"#, with: "\n",
                options: [.regularExpression, .caseInsensitive]
            )
            .split(separator: "\n").map(String.init).filter { !$0.allSatisfy(\.isWhitespace) }
    }

    /// The runs of words of `clause` that are a length, with how much more: "6 inches", "3 more inches", "another foot".
    private static func lengthRuns(_ clause: String) -> [Range<String.Index>] {
        let token =
            "(?:" + number + #"|(?:of|more|extra|additional|full|whole|good)\b|"# + unitWord
            + #"|(?:in|m)\b|['′’"″”])"#
        var runs: [Range<String.Index>] = []
        var start = clause.startIndex
        while let run = clause.range(
            of: #"(?<![\w-])"# + token + #"(?:[\s-]*"# + token + ")*",
            options: [.regularExpression, .caseInsensitive], range: start..<clause.endIndex)
        {
            if parseStep(String(clause[run])) != nil { runs.append(run) }
            start = run.upperBound
        }
        return runs
    }

    /// The one side `clause` changes and by how much, negative to take away; nil when it names no side, or two, or
    /// holds another length.
    private static func sideChange(_ clause: String) -> (WritableKeyPath<SizeChange, Double?>, Double)? {
        let runs = lengthRuns(clause)
        guard let run = runs.first, runs.count == 1, let meters = parseStep(String(clause[run])), meters > 0 else {
            return nil
        }
        let named = sideWords.filter { matches(clause, #"\b(?:"# + $0.words + #")\b"#) }
        guard named.count == 1, let side = named.first else { return nil }
        let before = String(clause[..<run.lowerBound])
        let after = String(clause[run.upperBound...])
        let isBy = matches(before, #"\bby\s*$"#)
        let grows = side.grows
        if let grows {
            // "6 inches wider", "wider by a foot", "widen it by a foot".
            guard matches(after, #"^\s*(?:"# + side.words + #")\b"#) || isBy else { return nil }
            return (side.side, grows ? meters : -meters)
        }
        // "3 more inches deep".
        if matches(String(clause[run]), #"\b(?:another|more|extra|additional)\b"#),
            matches(after, #"^\s*(?:wide|deep|tall|high)\b"#)
        {
            return (side.side, meters)
        }
        if matches(after, #"^\s*less\s+(?:wide|deep|tall|high)\b"#) { return (side.side, -meters) }
        let takes = matches(before, #"\b(?:"# + takeWords + #")\b"#)
        let adds = matches(before, #"\b(?:"# + addWords + #")\b"#)
        guard takes != adds else { return nil }
        // "reduce the depth by 2 inches"; "take 6 inches off the width", "add 2 inches to the height".
        let joint = takes ? "(?:off|from)" : "(?:to|on|onto)"
        guard isBy || matches(after, #"^\s*"# + joint + #"\b.*\b(?:"# + side.words + #")\b"#) else { return nil }
        return (side.side, takes ? -meters : meters)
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
    /// One number of a length, digits or a word.
    private static let number =
        #"(?:\d[\d./]*\s*[½¼¾⅓⅔⅛⅜⅝⅞]?|[½¼¾⅓⅔⅛⅜⅝⅞]|"# + spelledNumber + #"\b|(?:a|an|another|one|half|couple)\b)"#
    /// The number before a unit, if any.
    private static let amount =
        #"(?:(?:\d[\d./]*|a|an|one|half|couple|of|"# + spelledNumber + #")[\s-]*)*"#
    private static let comparative =
        #"\b(?:wider|broader|deeper|taller|higher|longer|larger|bigger|narrower|shallower|shorter|lower|smaller)\b"#

    /// Each side's words, with whether they grow it; nil for its name alone, which needs a verb.
    private static let sideWords:
        [(words: String, side: WritableKeyPath<SizeChange, Double?> & Sendable, grows: Bool?)] =
            [
                ("wider|broader|widen", \.width, true), ("narrower|narrow", \.width, false),
                ("width|wide", \.width, nil),
                ("deeper|deepen", \.depth, true), ("shallower", \.depth, false), ("depth|deep", \.depth, nil),
                ("taller|higher", \.height, true), ("lower", \.height, false), ("height|tall|high", \.height, nil),
            ]
    private static let takeWords = "take|cut|trim|shave|remove|lose|reduce|decrease|shrink"
    private static let addWords = "add|increase|extend|grow|raise|expand"
    /// A length beside a comparative or after a verb that changes a size.
    private static let sizeChangePattern =
        #"(?:(?:\b|(?<=\d))(?:"# + unitWord + #"|in\b|m\b)|['"′″’”])\s*"# + comparative
        + "|" + comparative + #".*\bby\s+"# + amount + unitWord
        + #"|\b(?:"# + takeWords + "|" + addWords
        + #"|widen|narrow|deepen|shorten|lengthen|enlarge)\b.*(?:\bby\b|\boff\b)"#
        + #"|^\s*by\s"#
    /// A length that is more of something the clause does not name: "another foot", "a foot more".
    private static let addedLengthPattern =
        #"\b(?:another|extra|additional)\s+"# + amount + unitWord + #"|\bmore\s+"# + unitWord + "|" + unitWord
        + #"\s*more\b"#
    /// A clause about a move, a turn or an add, whose length is its own.
    private static let otherEditPattern =
        #"\b(?:move|shift|slide|push|pull|nudge|scoot|bring|put|place|turn|rotate|add|left|right|forward|backward"#
        + #"|back|toward|towards|away|closer|further|farther)\b"#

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
