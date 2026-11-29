import Foundation

/// One piece of design practice in the playbook: what holds (`principle`), what it means on a floor plan (`inPlan`),
/// where it comes from, and the rules that measure it.
///
/// Neither text states a number a rule owns: a number is written as a placeholder, `{threshold:<ruleID>/<key>}` for
/// the rule's ideal range or `{threshold:<ruleID>/<key>/acceptable}` for its acceptable one, which the selection fills
/// in from `RuleConstants` (`PlaybookLint`, `PlaybookSelection.text(constants:catalog:)`).
public struct PlaybookEntry: Codable, Sendable, Equatable {
    /// Where an entry comes from: a work in the design sources, or general practice nobody has checked.
    public enum Source: Codable, Sendable, Equatable {
        case generalPractice
        /// The work by author, title and chapter or pattern, such as
        /// "Wharton and Codman, The Decoration of Houses (1897), ch. III".
        case cited(String)

        /// How `generalPractice` is written, in a file and in JSON.
        public static let generalPracticeText = "general practice, unverified"

        public init(text: String) {
            self = text == Source.generalPracticeText ? .generalPractice : .cited(text)
        }

        public var text: String {
            switch self {
            case .generalPractice: Source.generalPracticeText
            case .cited(let citation): citation
            }
        }

        public init(from decoder: any Decoder) throws {
            self.init(text: try decoder.singleValueContainer().decode(String.self))
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(text)
        }
    }

    /// The title in lowercase, with spaces as dashes (`id(forTitle:)`).
    public var id: String
    public var title: String
    public var principle: String
    public var inPlan: String
    public var source: Source
    /// The rules that measure what the entry asks for.
    public var ruleIDs: [RuleID]
    /// The line of the entry's `###` heading in its file, when it was read from one. Not encoded.
    public var line: Int?

    public init(
        id: String? = nil,
        title: String,
        principle: String,
        inPlan: String,
        source: Source,
        ruleIDs: [RuleID] = [],
        line: Int? = nil
    ) {
        self.id = id ?? PlaybookEntry.id(forTitle: title)
        self.title = title
        self.principle = principle
        self.inPlan = inPlan
        self.source = source
        self.ruleIDs = ruleIDs
        self.line = line
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, principle, inPlan, source, ruleIDs
    }

    /// `title` in lowercase with each run of spaces as one dash. Letters and digits are kept, and so are dashes; other
    /// characters, such as commas and apostrophes, are dropped, so the ID can be typed and named in a path.
    public static func id(forTitle title: String) -> String {
        title.lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map { word in String(word.filter { $0.isLetter || $0.isNumber || $0 == "-" }) }
            .filter { !$0.isEmpty }
            .joined(separator: "-")
    }
}

/// One Markdown file of the playbook: its front matter and its entries.
///
/// The file starts with YAML front matter holding exactly `title`, `appliesTo` (the room types it is for; `[]` for
/// every room) and `version`. Each entry is a `### <title>` heading followed by the lines `Principle: …`,
/// `In a plan: …`, `Source: …` and optionally ``Rules: `ruleA`, `ruleB` ``, each on one line, in any order, with blank
/// lines between them allowed. Prose and other headings before the first `###` heading, and after a `#` or `##`
/// heading that follows an entry, are not read.
public struct PlaybookFile: Codable, Sendable, Equatable {
    /// The file's path relative to the playbook's directory, such as `living-room.md`.
    public var path: String
    public var title: String
    /// The room types the file is for; empty for every room.
    public var appliesTo: [RoomType]
    /// The file's own revision, raised when its content changes.
    public var version: Int
    public var entries: [PlaybookEntry]

    public init(path: String, title: String, appliesTo: [RoomType], version: Int, entries: [PlaybookEntry]) {
        self.path = path
        self.title = title
        self.appliesTo = appliesTo
        self.version = version
        self.entries = entries
    }

    /// Whether the file applies to every room.
    public var isGeneral: Bool { appliesTo.isEmpty }

    /// The fields of a playbook file's front matter, and no others.
    static let frontMatterSchema = JSONSchema.record([
        "title": .text,
        "appliesTo": .array(items: .cases(of: RoomType.self), minItems: nil),
        "version": .integer,
    ])

    private struct FrontMatterFields: Decodable {
        var title: String
        var appliesTo: [RoomType]
        var version: Int
    }

    /// The file in `text`, its relative path `path`. Every error names `path` and, for the body, the line.
    ///
    /// The front matter is checked against its fields first (`frontMatterSchema`), so an unknown key, a missing one
    /// or a value of the wrong type is refused with its JSON Pointer, at the line of the first issue's top-level key
    /// when the front matter has one, else at line 1.
    ///
    /// An entry missing a line, a line it has twice, a line inside an entry that is none of its four, a `Rules:` line
    /// that is not backticked IDs, an empty title or value, and a title whose ID another entry in the file has are
    /// errors at their line.
    public static func parse(_ text: String, path: String) throws(PlaybookError) -> PlaybookFile {
        let text = FrontMatter.normalizingLineEndings(text)
        let json: Data
        let body: String
        do {
            (json, body) = try FrontMatter.split(text)
        } catch {
            throw .frontMatter(path: path, line: error.line, message: error.message)
        }
        let firstBodyLine = text.utf8.dropLast(body.utf8.count).count { $0 == 0x0A } + 1
        let issues = JSONSchemaValidator.validate(json, against: frontMatterSchema, definitions: [:])
        guard issues.isEmpty else {
            throw .frontMatter(
                path: path, line: keyLine(issues[0].path, in: text, before: firstBodyLine),
                message: issues.map(\.description).joined(separator: "; "))
        }
        let fields: FrontMatterFields
        do {
            fields = try ContractCoding.decoder.decode(FrontMatterFields.self, from: json)
        } catch {
            throw .frontMatter(path: path, line: 1, message: "\(error)")
        }
        guard !fields.title.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw .frontMatter(path: path, line: 1, message: "/title is empty")
        }
        guard fields.version >= 1 else {
            throw .frontMatter(path: path, line: 1, message: "/version is \(fields.version); a version is at least 1")
        }
        let entries = try parseEntries(body, firstLine: firstBodyLine, path: path)
        return PlaybookFile(
            path: path, title: fields.title, appliesTo: fields.appliesTo, version: fields.version, entries: entries)
    }

    /// The line, in a file's `text`, of the top-level front-matter key that a JSON Pointer's first token names: the
    /// first line before `bodyLine` that starts with the key and a colon, unindented. Line 1 when there is none, as
    /// for a missing key.
    static func keyLine(_ pointer: String, in text: String, before bodyLine: Int) -> Int {
        guard let token = pointer.split(separator: "/").first else { return 1 }
        let key = token.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (offset, line) in lines.enumerated().dropFirst() where offset + 1 < bodyLine {
            if line.hasPrefix(key + ":") || line.hasPrefix("\"\(key)\":") || line.hasPrefix("'\(key)':") {
                return offset + 1
            }
        }
        return 1
    }

    /// The labels of an entry's lines, by the field each fills.
    private static let labels: [(label: String, field: String)] = [
        ("Principle:", "principle"), ("In a plan:", "inPlan"), ("Source:", "source"), ("Rules:", "rules"),
    ]

    private static func parseEntries(
        _ body: String, firstLine: Int, path: String
    ) throws(PlaybookError) -> [PlaybookEntry] {
        var entries: [PlaybookEntry] = []
        var open: (title: String, line: Int, fields: [String: String])?

        func close() throws(PlaybookError) {
            guard let entry = open else { return }
            open = nil
            for (label, field) in labels where field != "rules" && entry.fields[field] == nil {
                throw .invalidEntry(
                    path: path, line: entry.line, message: "the entry '\(entry.title)' has no '\(label)' line")
            }
            let id = PlaybookEntry.id(forTitle: entry.title)
            if let earlier = entries.first(where: { $0.id == id }) {
                throw .invalidEntry(
                    path: path, line: entry.line,
                    message: "the entry '\(entry.title)' has the ID '\(id)', as the entry at line "
                        + "\(earlier.line ?? 0) does; give it another title")
            }
            entries.append(
                PlaybookEntry(
                    id: id, title: entry.title, principle: entry.fields["principle"] ?? "",
                    inPlan: entry.fields["inPlan"] ?? "", source: .init(text: entry.fields["source"] ?? ""),
                    ruleIDs: try ruleIDs(entry.fields["rules"], path: path, line: entry.line), line: entry.line))
        }

        let lines = body.split(separator: "\n", omittingEmptySubsequences: false)
        for (offset, rawLine) in lines.enumerated() {
            let lineNumber = firstLine + offset
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            if line == "###" || line.hasPrefix("### ") {
                try close()
                let title = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                guard !title.isEmpty else {
                    throw .invalidEntry(path: path, line: lineNumber, message: "an entry's '###' heading has no title")
                }
                open = (title, lineNumber, [:])
                continue
            }
            if line.hasPrefix("#") {
                try close()
                continue
            }
            guard var entry = open, !line.isEmpty else { continue }
            guard let (label, field) = labels.first(where: { line.hasPrefix($0.label) }) else {
                throw .invalidEntry(
                    path: path, line: lineNumber,
                    message: "expected 'Principle:', 'In a plan:', 'Source:' or 'Rules:' in the entry "
                        + "'\(entry.title)', each on one line")
            }
            guard entry.fields[field] == nil else {
                throw .invalidEntry(
                    path: path, line: lineNumber, message: "the entry '\(entry.title)' has a second '\(label)' line")
            }
            let value = String(line.dropFirst(label.count)).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty else {
                throw .invalidEntry(path: path, line: lineNumber, message: "the '\(label)' line is empty")
            }
            if field == "rules" {
                // Checked now, so a malformed list is reported at its own line.
                _ = try ruleIDs(value, path: path, line: lineNumber)
            }
            entry.fields[field] = value
            open = entry
        }
        try close()
        return entries
    }

    /// The rule IDs of a `Rules:` line's value: backticked IDs separated by commas.
    private static func ruleIDs(_ value: String?, path: String, line: Int) throws(PlaybookError) -> [RuleID] {
        guard let value else { return [] }
        var ids: [RuleID] = []
        for part in value.split(separator: ",", omittingEmptySubsequences: false) {
            let item = part.trimmingCharacters(in: .whitespaces)
            guard let match = item.wholeMatch(of: /`([A-Za-z0-9]+)`/) else {
                throw .invalidEntry(
                    path: path, line: line,
                    message: "'\(item)' on the 'Rules:' line is not a rule ID in backticks, such as `coffeeTableGap`")
            }
            ids.append(RuleID(rawValue: String(match.1)))
        }
        return ids
    }
}
