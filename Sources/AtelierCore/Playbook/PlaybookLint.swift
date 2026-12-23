import Foundation

/// A place where the playbook's text breaks its lint.
public struct PlaybookLintFinding: Sendable, Equatable, CustomStringConvertible {
    public enum Kind: String, Sendable, Equatable {
        /// A digit outside a placeholder.
        case digit
        /// A number word before a unit word, or `dozen`.
        case numberWord
        /// A placeholder naming a rule, key or range the catalog does not declare, or one that is malformed.
        case unknownThreshold
        /// A `Rules:` line naming a rule the catalog does not hold.
        case unknownRule
    }

    /// The file: a playbook file's path, or a profile's.
    public var path: String
    /// The line of the entry's heading, when the entry came from a playbook file read from disk.
    public var line: Int?
    /// The entry: a playbook entry's ID, or a profile's section and position, such as `arrangement 2`.
    public var entry: String
    /// The field the words are in: `principle`, `inPlan`, `rules`, or `text` for a profile's guidance.
    public var field: String
    public var kind: Kind
    /// The words that break the lint, as written.
    public var words: String

    public init(path: String, line: Int?, entry: String, field: String, kind: Kind, words: String) {
        self.path = path
        self.line = line
        self.entry = entry
        self.field = field
        self.kind = kind
        self.words = words
    }

    public var message: String {
        switch kind {
        case .digit, .numberWord:
            "states a number, '\(words)'; name the rule's threshold in a placeholder, "
                + "{threshold:<ruleID>/<key>}, or say it without a number"
        case .unknownThreshold:
            "has the placeholder '\(words)', which names no threshold the rules declare"
        case .unknownRule:
            "names the rule '\(words)', which the rule catalog does not hold"
        }
    }

    public var description: String {
        let location = line.map { "\(path):\($0)" } ?? path
        return "\(location): entry '\(entry)', \(field), \(message)"
    }
}

/// Keeps numbers out of the playbook's text, so every number a model reads comes from `RuleConstants`.
///
/// It reads every line the selection renders: each file's title; each playbook entry's title, `principle` and
/// `inPlan`; and each profile's title, summary and guidance entries (the shipped and override profiles and the
/// personal one). In each it reports a digit outside a placeholder; a number word (`numberWords`, hyphenated
/// compounds such as "twenty-five" included) with a unit word (`unitWords`) within the next three words, except that
/// `of` does not follow `one` ("one side of the room" is not a number); `a` or `an` directly before a unit word other
/// than `of` ("a foot above"); `dozen` anywhere, since it has no meaning but a count; and a placeholder that names a
/// rule or key `catalog` does not declare, or a range that threshold does not have. For a playbook entry it also
/// reports a `Rules:` line naming a rule the catalog does not hold.
public enum PlaybookLint {
    /// Words that state a quantity. A hyphenated compound ("twenty-five") is read as its parts.
    public static let numberWords: Set<String> = [
        "half", "third", "thirds", "quarter", "twice", "double", "dozen", "one", "two", "three", "four", "five", "six",
        "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen",
        "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
        "hundred",
    ]

    /// Words that make a number word a measurement, `of` among them, since "a third of" is a share. `in` and `m` are
    /// left out, though they abbreviate units, because they read as prose: "one in the corner".
    public static let unitWords: Set<String> = [
        "inch", "inches", "foot", "feet", "ft", "yard", "yards", "meter", "meters", "centimeter",
        "centimeters", "cm", "millimeter", "millimeters", "mm", "percent", "degree", "degrees", "of",
    ]

    /// Number words that count something wherever they stand.
    public static let countWords: Set<String> = ["dozen"]

    /// Articles that state a quantity of one when a unit word follows them directly.
    public static let articles: Set<String> = ["a", "an"]

    /// How many words after a number word a unit word is looked for.
    public static let unitWordReach = 3

    public static func check(_ playbook: Playbook, catalog: RuleCatalog, constants: RuleConstants)
        -> [PlaybookLintFinding]
    {
        let thresholds = Dictionary(
            catalog.rules.map { ($0.id, $0.thresholds(constants)) }, uniquingKeysWith: { first, _ in first })
        var findings: [PlaybookLintFinding] = []

        for file in playbook.files {
            for (kind, words) in problems(in: file.title, thresholds: thresholds) {
                findings.append(
                    PlaybookLintFinding(
                        path: file.path, line: 1, entry: "file", field: "title", kind: kind, words: words))
            }
            for entry in file.entries {
                func add(_ field: String, _ kind: PlaybookLintFinding.Kind, _ words: String) {
                    findings.append(
                        PlaybookLintFinding(
                            path: file.path, line: entry.line, entry: entry.id, field: field, kind: kind,
                            words: words))
                }
                for (field, text) in [("title", entry.title), ("principle", entry.principle), ("inPlan", entry.inPlan)]
                {
                    for (kind, words) in problems(in: text, thresholds: thresholds) { add(field, kind, words) }
                }
                for ruleID in entry.ruleIDs where thresholds[ruleID] == nil {
                    add("rules", .unknownRule, ruleID.rawValue)
                }
            }
        }

        let profiles = playbook.profiles.map { ($0, playbook.profilePaths[$0.id] ?? "profiles/\($0.id).md") }
        let personal = playbook.personal.map { [($0, playbook.personalPath ?? "profile.md")] } ?? []
        for (profile, path) in profiles + personal {
            for (field, text) in [("title", profile.title), ("summary", profile.summary)] {
                for (kind, words) in problems(in: text, thresholds: thresholds) {
                    findings.append(
                        PlaybookLintFinding(
                            path: path, line: nil, entry: "profile", field: field, kind: kind, words: words))
                }
            }
            for (section, entries) in [
                ("arrangement", profile.arrangement), ("avoid", profile.avoid),
                ("covering guidance", profile.coveringGuidance ?? []),
            ] {
                for (index, entry) in entries.enumerated() {
                    for (kind, words) in problems(in: entry.text, thresholds: thresholds) {
                        findings.append(
                            PlaybookLintFinding(
                                path: path, line: nil, entry: "\(section) \(index + 1)", field: "text", kind: kind,
                                words: words))
                    }
                }
            }
        }
        return findings
    }

    /// Every problem in one text, in the order found: placeholders first, then digits and number words in the text
    /// with its placeholders taken out.
    static func problems(
        in text: String, thresholds: [RuleID: [RuleThreshold]]
    ) -> [(PlaybookLintFinding.Kind, String)] {
        var problems: [(PlaybookLintFinding.Kind, String)] = []
        var stripped = ""
        var rest = text.startIndex
        for placeholder in ThresholdPlaceholder.all(in: text) {
            if placeholder.threshold(in: thresholds) == nil {
                problems.append((.unknownThreshold, placeholder.text))
            }
            stripped += text[rest..<placeholder.range.lowerBound] + " "
            rest = placeholder.range.upperBound
        }
        stripped += text[rest...]
        if let unclosed = stripped.range(of: "{threshold") {
            problems.append((.unknownThreshold, String(stripped[unclosed.lowerBound...])))
        }
        problems += digits(in: stripped).map { (.digit, $0) }
        problems += numberWordPhrases(in: stripped).map { (.numberWord, $0) }
        return problems
    }

    /// Each run of digits, with the word after it when there is one ("18 inches").
    static func digits(in text: String) -> [String] {
        var runs: [String] = []
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isNumber else {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex,
                text[end].isNumber
                    || ([".", ","].contains(text[end]) && text.index(after: end) < text.endIndex
                        && text[text.index(after: end)].isNumber)
            {
                end = text.index(after: end)
            }
            var phraseEnd = end
            var next = end
            while next < text.endIndex, text[next] == " " { next = text.index(after: next) }
            if next > end, next < text.endIndex, text[next].isLetter {
                phraseEnd = text[next...].firstIndex { !$0.isLetter } ?? text.endIndex
            }
            runs.append(String(text[index..<phraseEnd]))
            index = end
        }
        return runs
    }

    /// Each phrase from a number word to the unit word within `unitWordReach` words after it, and each count word on
    /// its own, as written.
    static func numberWordPhrases(in text: String) -> [String] {
        let words = text.ranges(of: /[A-Za-z]+(?:['’][A-Za-z]+)*/).map { (range: $0, word: text[$0].lowercased()) }
        var phrases: [String] = []
        var index = 0
        while index < words.count {
            let word = words[index].word
            if articles.contains(word), index + 1 < words.count, words[index + 1].word != "of",
                unitWords.contains(words[index + 1].word)
            {
                phrases.append(String(text[words[index].range.lowerBound..<words[index + 1].range.upperBound]))
                index += 2
                continue
            }
            guard numberWords.contains(word) else {
                index += 1
                continue
            }
            let reach = words[(index + 1)..<min(words.count, index + 1 + unitWordReach)]
            let isUnit = { (candidate: String) in unitWords.contains(candidate) && !(word == "one" && candidate == "of")
            }
            if let unit = reach.firstIndex(where: { isUnit($0.word) }) {
                phrases.append(String(text[words[index].range.lowerBound..<words[unit].range.upperBound]))
                index = unit + 1
            } else if countWords.contains(word) {
                phrases.append(String(text[words[index].range]))
                index += 1
            } else {
                index += 1
            }
        }
        return phrases
    }
}

/// `{threshold:<ruleID>/<key>}`, a rule's ideal range for a measurement key, or
/// `{threshold:<ruleID>/<key>/acceptable}`, its acceptable range, in a playbook text.
public struct ThresholdPlaceholder: Sendable, Equatable {
    public enum Bound: String, Sendable, Equatable {
        case ideal
        case acceptable
    }

    /// The placeholder as written, braces included.
    public var text: String
    public var range: Range<String.Index>
    /// `nil` when the placeholder is malformed.
    public var ruleID: RuleID?
    public var key: String?
    public var bound: Bound

    /// Every `{threshold:…}` in `text`, in order.
    public static func all(in text: String) -> [ThresholdPlaceholder] {
        // Most texts hold none, and building the expression costs far more than looking for its first character.
        guard text.utf8.contains(UInt8(ascii: "{")) else { return [] }
        return text.matches(of: /\{threshold:([^{}]*)\}/).map { match in
            let parts = match.1.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let wellFormed =
                (parts.count == 2 || (parts.count == 3 && parts[2] == Bound.acceptable.rawValue))
                && parts.prefix(2).allSatisfy { !$0.isEmpty }
            return ThresholdPlaceholder(
                text: String(match.0), range: match.range, ruleID: wellFormed ? RuleID(rawValue: parts[0]) : nil,
                key: wellFormed ? parts[1] : nil, bound: parts.count == 3 ? .acceptable : .ideal)
        }
    }

    /// The range the placeholder names, when the rule declares its key and that range.
    public func threshold(
        in thresholds: [RuleID: [RuleThreshold]]
    ) -> (unit: RuleMeasurement.Unit, ClosedRange<Double>)? {
        guard let ruleID, let key, let threshold = thresholds[ruleID]?.first(where: { $0.key == key }) else {
            return nil
        }
        let range = bound == .ideal ? threshold.ideal : threshold.acceptable
        return range.map { (threshold.unit, $0) }
    }
}
