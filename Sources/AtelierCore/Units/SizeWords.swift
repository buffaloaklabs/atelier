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

/// What a request says of an item's size (decision 1203). Core changes a side only where the words name one side, one
/// length and which way; every other length near a size is asked about, never passed over and never taken as the size.
extension LengthWords {
    /// Whether the clause of `request` that holds `length` says how much to change a size by, not the size: "a foot
    /// wider", "another foot", "wider by a foot", "6 inches off the width". With `length` in no clause as written, or
    /// empty, whether any clause does.
    public static func addsToASize(_ request: String, length: String = "") -> Bool {
        let clauses = clauses(of: request)
        let holding = clauses.filter { $0.range(of: length, options: .caseInsensitive) != nil }
        return (holding.isEmpty ? clauses : holding).contains { clause in
            switch sizeReading(clause) {
            case .change, .unclearChange: true
            case .size, .length, .side, .other: false
            }
        }
    }

    /// Whether `request` states a length about an item's size, or about nothing Core can tell: one in a clause that is
    /// no move, turn, swap or add.
    public static func statesASize(_ request: String) -> Bool {
        clauses(of: request).contains { clause in
            switch sizeReading(clause) {
            case .change, .unclearChange, .size, .length: true
            case .side, .other: false
            }
        }
    }

    /// Whether `request` says a length is the size itself: "6 feet wide", "to 6 feet", "8 feet by 5 feet".
    public static func statesASizeItself(_ request: String) -> Bool {
        clauses(of: request).contains { clause in
            if case .size = sizeReading(clause) { return true }
            return false
        }
    }

    /// How many clauses of `request` speak of an item's size, with a length or without ("the rug smaller").
    public static func sizeClauseCount(_ request: String) -> Int {
        clauses(of: request).count { clause in
            if case .other = sizeReading(clause) { return false }
            return true
        }
    }

    /// `request` without the clauses about a size, so that their lengths are not read as a move's.
    public static func withoutSizeClauses(_ request: String) -> String {
        clauses(of: request).filter { clause in
            switch sizeReading(clause) {
            case .change, .unclearChange, .size: false
            case .length, .side, .other: true
            }
        }.joined(separator: "\n")
    }

    /// Whether a swap or an add in `request` states a length: "swap it for one 6 inches narrower", "add a 6-foot
    /// sofa".
    public static func swapOrAddStatesLength(_ request: String) -> Bool {
        split(withoutItemSizes(request, ofNamedItems: true)).contains { isSwapOrAdd($0) && statesLength($0) }
    }

    /// How much `request` adds to an item's sides: "6 inches narrower and 3 inches deeper", "wider by a foot", "take 6
    /// inches off the width". Nil unless every clause about a size gives one side one length, each side once. "Longer",
    /// "shorter" and "bigger" name no side, and neither does "another foot"; "wider and deeper by 6 inches", "on each
    /// side" and "6 to 8 inches" do not say how much.
    public static func sizeChange(in request: String) -> SizeChange? {
        var change = SizeChange()
        for clause in clauses(of: request) {
            switch sizeReading(clause) {
            case .other: continue
            case .unclearChange, .size, .length, .side: return nil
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
        /// A length added to or taken from a size that Core cannot place.
        case unclearChange
        /// A length said to be the size.
        case size
        /// Another length, which may be the size.
        case length
        /// Words about a size with no length: "and deeper", "shrink the rug".
        case side
        /// Nothing about a size: no length, or the length of a move, a swap or an add.
        case other
    }

    private static func sizeReading(_ clause: String) -> SizeReading {
        if isSwapOrAdd(clause) { return .other }
        let runs = lengthRuns(clause)
        if runs.isEmpty {
            // "Make the rug the same width" changes the rug; "but keep the depth" and "same depth" change nothing.
            let isSame = matches(clause, #"\bsame\s+(?:width|depth|height|length|size)\b"#)
            if isSame, matches(clause, #"\b(?:make|give|resize|have|be)\b"#) { return .side }
            if matches(clause, #"\b(?:keep|leave|same|unchanged)\b"#) { return .other }
        }
        // "Move the lamp 2 feet from the tall bookcase": the length is the move's.
        if let run = runs.first, matches(clause, movingVerb), matches(String(clause[run.upperBound...]), awayWords) {
            return .other
        }
        let changes = matches(clause, comparative) || matches(clause, #"\b(?:"# + changeWords + #")\b"#)
        let isOther = matches(clause, otherEditWords)
        guard statesLength(clause) || !runs.isEmpty else {
            return !isOther && (changes || matches(clause, #"\b(?:width|depth|height)\b"#)) ? .side : .other
        }
        if matches(clause, notOneLength) { return isOther && !changes ? .other : .unclearChange }
        if let run = runs.first, runs.count == 1, let (side, meters) = sideChange(clause, run) {
            return .change(side, meters)
        }
        // "Move it up to 2 feet left" is a move's length, whatever the size words read.
        let namesASide = matches(clause, #"\b(?:width|depth|height|wide|deep|tall|high|long)\b"#)
        if isOther, !changes, !namesASide { return .other }
        if !matches(clause, addedWords), matches(clause, sizeItself) { return .size }
        if matches(clause, besideComparative) { return .unclearChange }
        if isOther, !matches(clause, #"\b(?:width|depth|height)\b"#) { return .other }
        return changes || matches(clause, addedWords) || matches(clause, #"^\s*by\b"#) ? .unclearChange : .length
    }

    /// Whether a clause swaps an item or adds one, whose length is another item's: not "add a foot to the width".
    private static func isSwapOrAdd(_ clause: String) -> Bool {
        matches(
            clause,
            #"\b(?:swap|replace|exchange|trade)\b|\badd\s+(?:an?|another|one|the|some)\s+(?!(?:couple|half|full)\b)"#
                + #"(?!(?:"# + number + #"|more|extra|additional|\s)*"# + unitWord + #"\s+(?:to|of|more)\b)(?!"#
                + unitWord + ")")
    }

    /// The parts of `request` that each say one thing, without the lengths that describe an item. "One foot and six
    /// inches" stays in one.
    static func clauses(of request: String) -> [String] { split(withoutItemSizes(request)) }

    private static func split(_ request: String) -> [String] {
        plainLengths(request)
            .replacingOccurrences(
                of: #"((?:\b|(?<=\d))(?:foot|feet|ft)|['′’])\s+and\s+(?="# + number
                    + #"[\s-]*(?:inch|inches|in|["″”])(?![a-z]))"#,
                with: "$1 ", options: [.regularExpression, .caseInsensitive]
            )
            .replacingOccurrences(
                of: #"[,;:\n]|\.(?=\s|$)|\b(?:and|then|but|while)\b"#, with: "\n",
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
            // "6 inches of width": the last word is the side's.
            let joint = clause.range(
                of: #"(?<=[a-z'′’"″”])\s+(?:of|in)$"#, options: [.regularExpression, .caseInsensitive], range: run)
            let length = run.lowerBound..<(joint?.lowerBound ?? run.upperBound)
            if parseStep(String(clause[length])) != nil { runs.append(length) }
            start = run.upperBound
        }
        return runs
    }

    /// The one side the length at `run` changes and by how much, negative to take away; nil when the words beside it
    /// name no side, or two. An adjective elsewhere ("the tall bookcase") names none.
    private static func sideChange(_ clause: String, _ run: Range<String.Index>)
        -> (WritableKeyPath<SizeChange, Double?>, Double)?
    {
        guard let meters = parseStep(String(clause[run])), meters > 0 else { return nil }
        // "Wider than the rug" is measured from the rug, not from the item.
        if matches(clause, thanAnother) { return nil }
        let before = String(clause[..<run.lowerBound])
        let after = String(clause[run.upperBound...])
        // "6 inches wider".
        for side in sideWords where matches(after, #"^\s*(?:"# + side.comparatives + #")\b"#) {
            let rest = after.replacingOccurrences(
                of: #"^\s*[a-z]+"#, with: "", options: [.regularExpression, .caseInsensitive])
            if matches(rest, comparative) { return nil }
            return (side.side, side.grows ? meters : -meters)
        }
        // "3 more inches deep", "6 inches less deep", "6 inches too wide".
        let isMore = matches(String(clause[run]), #"\b(?:another|more|extra|additional)\b"#)
        let isLess = matches(after, #"^\s*(?:less|too)\b"#)
        if isMore != isLess,
            let side = sideWords.first(where: {
                matches(after, #"^\s*(?:(?:less|too)\s+)?(?:"# + $0.adjectives + #")\b"#)
            })
        {
            return (side.side, isLess ? -meters : meters)
        }
        let isBy = matches(before, #"\bby\s*(?:"# + nearly + #"\s*)?$"#)
        if isBy {
            // "wider by a foot", "widen the narrow table by a foot".
            let governing = sideWords.filter {
                matches(before, #"\b(?:"# + $0.comparatives + #")\b|^\s*(?:please\s+)?(?:"# + $0.verbs + #")\b"#)
            }
            if let side = governing.first {
                guard governing.count == 1 else { return nil }
                return (side.side, side.grows ? meters : -meters)
            }
        }
        // "reduce the depth by 2 inches"; "take 6 inches off the width", "add 2 inches to the height" or "of height".
        let nouns = sideWords.filter { $0.grows && matches(clause, #"\b"# + $0.noun + #"\b"#) }
        let takes = matches(before, #"\b(?:"# + takeWords + #")\b"#)
        let adds = matches(before, #"\b(?:"# + addWords + #")\b"#)
        guard let side = nouns.first, nouns.count == 1, takes != adds else { return nil }
        let joint = takes ? "(?:off|from|of)" : "(?:to|on|onto|of|in)"
        guard isBy || matches(after, #"^\s*"# + joint + #"\b.*\b"# + side.noun + #"\b"#) else { return nil }
        return (side.side, takes ? -meters : meters)
    }

    /// One way one side changes, in words.
    private struct SideWords: Sendable {
        var side: WritableKeyPath<SizeChange, Double?> & Sendable
        var grows: Bool
        var comparatives: String
        var verbs: String
        var adjectives: String
        var noun: String
    }

    private static let sideWords: [SideWords] = [
        SideWords(
            side: \.width, grows: true, comparatives: "wider|broader", verbs: "widen", adjectives: "wide",
            noun: "width"),
        SideWords(
            side: \.width, grows: false, comparatives: "narrower", verbs: "narrow", adjectives: "wide", noun: "width"),
        SideWords(
            side: \.depth, grows: true, comparatives: "deeper", verbs: "deepen", adjectives: "deep", noun: "depth"),
        SideWords(
            side: \.depth, grows: false, comparatives: "shallower", verbs: "shallower", adjectives: "deep",
            noun: "depth"),
        SideWords(
            side: \.height, grows: true, comparatives: "taller|higher", verbs: "heighten", adjectives: "tall|high",
            noun: "height"),
        SideWords(
            side: \.height, grows: false, comparatives: "lower", verbs: "lower", adjectives: "tall|high",
            noun: "height"),
    ]

    private static let movingVerb = #"\b(?:move|shift|slide|push|pull|nudge|scoot|bring|put|place)\b"#
    private static let awayWords = #"^\s*(?:from|away|off|left|right|back|forward|toward|towards|closer|over)\b"#

    /// A change measured from another item: "wider than the rug", but not "wider than now".
    private static let thanAnother = #"\bthan\b(?!\s+(?:now|before|it\s+is|it['’]s|currently)\b)"#

    /// One number of a length, digits or a word.
    private static let number =
        #"(?:\d[\d./]*\s*[½¼¾⅓⅔⅛⅜⅝⅞]?|[½¼¾⅓⅔⅛⅜⅝⅞]|"# + spelledNumber + #"\b|(?:a|an|another|one|half|couple)\b)"#
    /// A length with its number.
    private static let length =
        number + #"(?:[\s-]*"# + number + ")*" + #"[\s-]*(?:of\s+)?(?:"# + unitWord + #"|in\b|m\b|['′’"″”])"#
    /// The words that say one size is more or less than another. "Lower" is also a verb, and asks when it is one.
    static let comparative =
        #"\b(?:wider|broader|deeper|taller|higher|longer|larger|bigger|thicker|fatter|narrower|shallower|shorter|lower"#
        + #"|smaller|slimmer|thinner|skinnier|leaner)\b"#
    private static let takeWords = "take|cut|trim|shave|remove|lose|reduce|decrease|shrink|down"
    private static let addWords = "add|increase|extend|grow|raise|expand|up"
    private static let changeWords =
        "take|cut|trim|shave|lose|reduce|decrease|shrink|add|increase|extend|grow|raise|expand|widen|narrow|deepen"
        + "|heighten|lengthen|shorten|enlarge|resize|scale|size\\s+(?:up|down)"
    /// Words for how much more or less, whatever the clause is about.
    private static let addedWords =
        #"\b(?:(?:more|less)\b(?!\s+than)|extra\b|additional\b|off\b|too\b)"#
        + #"|\banother\s+(?:"# + number + #"[\s-]*)*(?:of\s+)?"# + unitWord
    /// "On each side", or two numbers for one length: "6 to 8 inches".
    private static let notOneLength =
        #"\b(?:each|both|either)\s+(?:side|end|way|edge)|\b(?:all|every)\s+(?:(?:four|the)\s+)?(?:sides?|a?round)\b"#
        + #"|\bper\s+side\b|(?:\d|"# + spelledNumber
        + #"\b|\b(?:an?|one))\s*(?:"# + unitWord + #"\s*)?(?:to|or|-|–)\s*(?:\d|"# + spelledNumber + #")"#
    /// A length beside a comparative: "6 inches slimmer", "bigger by a foot".
    private static let besideComparative =
        length + #"\s*"# + comparative + "|" + comparative + #".*\bby\s+(?:"# + nearly + #"\s+)?"# + length
    /// A length that is the size: "6 feet wide", "to 6 feet", "8 feet by 5 feet", "the width 6 feet".
    private static let sizeItself =
        length + #"\s*(?:wide|deep|tall|high|long|in\s+(?:width|depth|height|length))\b|\bto\s+(?:be\s+)?(?:"# + nearly
        + #"\s+)?"# + length + "|" + length + #"\s*(?:by|x|×)\s*"# + length
    /// A clause about a move, a turn or an add, whose length is its own.
    private static let otherEditWords =
        #"\b(?:move|shift|slide|push|pull|nudge|scoot|bring|put|place|turn|rotate|left|right|forward|backward"#
        + #"|back|toward|towards|away|over|closer|further|farther)\b"#
}
