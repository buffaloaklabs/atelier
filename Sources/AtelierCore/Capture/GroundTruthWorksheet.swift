import Foundation

/// The plain-text worksheet a person fills in with a tape measure, in feet and inches, and its conversion to
/// `GroundTruth`.
///
/// One entry per line, `key: value`; blank lines and lines starting with `#` are ignored:
///
/// ```
/// room: Living room
/// ceiling: 8' 0 1/16"
/// wall A: 14' 0 1/8"
/// wall B: 16' 0 1/8"
/// opening front door: door on A at 11 13/16" width 35 13/16" sill 0" height 6' 8"
/// opening window: window on B at 4' 11" width 3' 11 1/4"
/// notes: Tape measure, one person.
/// ```
///
/// Walls are listed counterclockwise as seen from above, starting at the wall with the main door; wall labels are one
/// word. An opening is `<kind> on <wall> at <offset> width <width>`, optionally followed by `sill <height>` and
/// `height <height>`, where the offset runs from the wall's start (the corner where you begin walking along it) to
/// the opening's near edge. Kinds are `door`, `window`, `passage` and `closet`. Lengths are feet and inches with
/// optional sixteenths (`12' 6 1/2"`, `12'6-1/2"`, `6 1/2"`, `8'`), or meters (`2.44 m`). Curly quotes, primes, tabs, a
/// byte-order mark and Windows line endings are accepted; a file saved as rich text is refused with a message that
/// says how to fix it.
public enum GroundTruthWorksheet {
    public struct ParseError: Error, Sendable, Equatable, CustomStringConvertible {
        /// One-based; zero for a problem with the worksheet as a whole.
        public var line: Int
        public var message: String

        public init(line: Int, message: String) {
            self.line = line
            self.message = message
        }

        public var description: String {
            line > 0 ? "Worksheet line \(line): \(message)" : "Worksheet: \(message)"
        }
    }

    public static func parse(_ rawText: String) throws(ParseError) -> GroundTruth {
        let text = normalized(rawText)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{\\rtf") {
            throw ParseError(
                line: 0,
                message: "is rich text (RTF), not plain text. In TextEdit choose Format > Make Plain Text and save "
                    + "again, or create the file with `pbpaste > worksheet.txt` after copying the template")
        }
        var roomName: String?
        var ceiling: Double?
        var walls: [GroundTruth.WallTruth] = []
        var openings: [(line: Int, opening: GroundTruth.OpeningTruth)] = []
        var notes: [String] = []

        for (index, rawLine) in text.components(separatedBy: .newlines).enumerated() {
            let lineNumber = index + 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else {
                throw ParseError(line: lineNumber, message: "expected `key: value`, found '\(line)'")
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let lowered = key.lowercased()

            if lowered == "room" {
                roomName = value
            } else if lowered == "ceiling" {
                ceiling = try requireLength(value, line: lineNumber, what: "the ceiling height")
            } else if lowered == "notes" {
                notes.append(value)
            } else if lowered.hasPrefix("wall ") {
                let label = String(key.dropFirst("wall ".count)).trimmingCharacters(in: .whitespaces)
                guard !label.isEmpty, !label.contains(where: \.isWhitespace) else {
                    throw ParseError(line: lineNumber, message: "a wall label must be one word, such as `A`")
                }
                guard !walls.contains(where: { $0.label == label }) else {
                    throw ParseError(line: lineNumber, message: "wall '\(label)' is listed twice")
                }
                walls.append(
                    .init(label: label, length: try requireLength(value, line: lineNumber, what: "wall \(label)")))
            } else if lowered.hasPrefix("opening ") {
                let label = String(key.dropFirst("opening ".count)).trimmingCharacters(in: .whitespaces)
                openings.append((lineNumber, try opening(label: label, value, line: lineNumber)))
            } else {
                throw ParseError(
                    line: lineNumber,
                    message: "unknown key '\(key)'; expected room, ceiling, wall <label>, opening <label> or notes")
            }
        }

        guard let roomName, !roomName.isEmpty else {
            throw ParseError(line: 0, message: "has no `room:` line")
        }
        guard walls.count >= 3 else {
            throw ParseError(line: 0, message: "lists \(walls.count) wall(s); a room needs at least three")
        }
        for (line, opening) in openings where !walls.contains(where: { $0.label == opening.wallLabel }) {
            throw ParseError(
                line: line,
                message: "opening '\(opening.label)' is on wall '\(opening.wallLabel)', which is not listed")
        }
        return GroundTruth(
            roomName: roomName, ceilingHeight: ceiling, walls: walls, openings: openings.map(\.opening),
            notes: notes.isEmpty ? nil : notes.joined(separator: "\n"))
    }

    /// `text` with what editors add undone: a byte-order mark, Windows and old Mac line endings, curly quotes
    /// (TextEdit's smart quotes), tabs and non-breaking spaces.
    static func normalized(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if result.hasPrefix("\u{FEFF}") {
            result.removeFirst()
        }
        for (from, to) in [
            ("\u{2019}", "'"), ("\u{2018}", "'"), ("\u{201D}", "\""), ("\u{201C}", "\""), ("\u{2032}", "'"),
            ("\u{2033}", "\""), ("\t", " "), ("\u{00A0}", " "),
        ] {
            result = result.replacingOccurrences(of: from, with: to)
        }
        return result
    }

    /// A length in meters from feet and inches (`12' 6 1/2"`, `6-1/2"`, `8'`, `12′ 6½″`) or a metric length
    /// (`2.44 m`), or `nil` when `text` is neither.
    public static func length(_ text: String) -> Double? {
        let normalized = normalized(text).trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "½", with: " 1/2")
        guard normalized.contains("'") || normalized.contains("\"") else {
            return Length.parse(text)
        }
        var feet = 0.0
        var rest = Substring(normalized)
        if let mark = rest.firstIndex(of: "'") {
            guard let value = Double(rest[..<mark].trimmingCharacters(in: .whitespaces)), value >= 0 else {
                return nil
            }
            feet = value
            rest = rest[rest.index(after: mark)...]
        }
        let inchesText = rest.trimmingCharacters(in: .whitespaces)
        var inches = 0.0
        if !inchesText.isEmpty {
            guard inchesText.hasSuffix("\""), let value = self.inches(String(inchesText.dropLast())) else { return nil }
            inches = value
        }
        return feet * Length.metersPerFoot + inches * Length.metersPerInch
    }

    /// `6`, `6.5`, `6 1/2`, `6-1/2` or `1/2`, in inches.
    private static func inches(_ text: String) -> Double? {
        let parts = text.replacingOccurrences(of: "-", with: " ").split(whereSeparator: \.isWhitespace)
        func fraction(_ part: Substring) -> Double? {
            let pieces = part.split(separator: "/")
            guard pieces.count == 2, let top = Double(pieces[0]), let bottom = Double(pieces[1]), bottom > 0 else {
                return nil
            }
            return top / bottom
        }
        switch parts.count {
        case 1:
            return parts[0].contains("/") ? fraction(parts[0]) : Double(parts[0])
        case 2:
            guard let whole = Double(parts[0]), let part = fraction(parts[1]) else { return nil }
            return whole + part
        default:
            return nil
        }
    }

    private static func requireLength(_ text: String, line: Int, what: String) throws(ParseError) -> Double {
        guard let value = length(text), value.isFinite, value >= 0 else {
            throw ParseError(
                line: line, message: "'\(text)' is not a length for \(what); write feet and inches like 12' 6 1/2\"")
        }
        return value
    }

    private static let kinds: [String: Opening.Kind] = [
        "door": .door, "window": .window, "passage": .passage, "closet": .closetDoor, "closetdoor": .closetDoor,
    ]

    /// `<kind> on <wall> at <offset> width <width> [sill <height>] [height <height>]`.
    private static func opening(label: String, _ value: String, line: Int) throws(ParseError)
        -> GroundTruth.OpeningTruth
    {
        guard !label.isEmpty else { throw ParseError(line: line, message: "an opening needs a label") }
        let words = value.split(whereSeparator: \.isWhitespace).map(String.init)
        let keywords: Set = ["on", "at", "width", "sill", "height"]
        guard let kindWord = words.first, let kind = kinds[kindWord.lowercased()] else {
            throw ParseError(
                line: line, message: "an opening starts with its kind: door, window, passage or closet")
        }
        var fields: [String: [String]] = [:]
        var current: String?
        for word in words.dropFirst() {
            if keywords.contains(word.lowercased()) && fields[word.lowercased()] == nil {
                current = word.lowercased()
                fields[current!] = []
            } else if let key = current {
                fields[key, default: []].append(word)
            } else {
                throw ParseError(line: line, message: "unexpected '\(word)' after the opening's kind")
            }
        }
        func text(_ key: String) -> String? {
            fields[key].map { $0.joined(separator: " ") }
        }
        guard let wall = text("on"), !wall.isEmpty, let offset = text("at"), let width = text("width") else {
            throw ParseError(line: line, message: "expected `<kind> on <wall> at <offset> width <width>`")
        }
        var sill: Double?
        if let value = text("sill") {
            sill = try requireLength(value, line: line, what: "the sill of '\(label)'")
        }
        var height: Double?
        if let value = text("height") {
            height = try requireLength(value, line: line, what: "the height of '\(label)'")
        }
        return GroundTruth.OpeningTruth(
            label: label, kind: kind, wallLabel: wall,
            offsetFromWallStart: try requireLength(offset, line: line, what: "the offset of '\(label)'"),
            width: try requireLength(width, line: line, what: "the width of '\(label)'"), sillHeight: sill,
            height: height)
    }
}
