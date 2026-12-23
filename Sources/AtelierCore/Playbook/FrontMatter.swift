import Foundation
import Yams

/// What is wrong with a file's front matter. Every line is a line of the whole file, the opening `---` being line 1.
public enum FrontMatterError: Error, Equatable, CustomStringConvertible {
    /// The file does not start with a line that is exactly `---`.
    case missingOpening
    /// No later line is exactly `---`.
    case missingClosing
    /// The YAML is not a mapping; `line` is where its value starts, or the line after the opening when it is empty.
    case notAMapping(line: Int)
    /// The YAML does not parse, or holds a value JSON cannot (an infinite or not-a-number float, a key that is not a
    /// scalar, a key more than once).
    case invalidYAML(line: Int, message: String)
    /// The YAML uses a feature the reader refuses: an anchor, an alias, a tag or a merge key.
    case unsupportedYAML(line: Int, feature: String)

    /// The line the problem is on: line 1, the opening, when the front matter is missing or unclosed.
    public var line: Int {
        switch self {
        case .missingOpening, .missingClosing: 1
        case .notAMapping(let line), .invalidYAML(let line, _), .unsupportedYAML(let line, _): line
        }
    }

    public var message: String {
        switch self {
        case .missingOpening: "the file does not start with front matter: a line that is exactly '---'"
        case .missingClosing: "the front matter is not closed by a line that is exactly '---'"
        case .notAMapping: "the front matter is not a YAML mapping of keys to values"
        case .invalidYAML(_, let message): message
        case .unsupportedYAML(_, let feature):
            "the front matter uses a YAML \(feature), which is not supported; write the value out in full"
        }
    }

    public var description: String {
        "line \(line): \(message)"
    }
}

/// YAML front matter: the mapping between a file's first line, `---`, and the next line that is exactly `---`.
///
/// The YAML is read under YAML 1.2's core schema, as far as a profile needs it, and converted to JSON, so every
/// contract still decodes through `ContractCoding.decoder` alone. Only a plain `true`, `True`, `TRUE`, `false`, `False`
/// or `FALSE` is a boolean, and only a plain `null`, `Null`, `NULL`, `~` or empty value is null, so `yes`, `no`, `on`,
/// `off` and `y` stay strings. Plain integers (`12`, `-3`, `012`, `0o17`, `0x1F`) and floats (`0.6`, `1e3`) are
/// numbers; `.inf` and `.nan` are refused, since JSON has neither. A quoted or block scalar is always a string.
/// Anchors, aliases, tags and merge keys are refused with their line, an alias before the anchor it names, since the
/// alias is where the repeated value is used. A JSON object is valid YAML and reads the same.
///
/// This file is the only one in `AtelierCore` that imports Yams.
public enum FrontMatter {
    /// The front matter as JSON, and the rest of the file after the closing line.
    ///
    /// Line endings are read as `\n` whatever the file uses (`\r\n` and a lone `\r` become `\n` first), so a CRLF
    /// file reads, and numbers its lines, as its LF copy does; the body comes back with `\n` line endings.
    public static func split(_ text: String) throws(FrontMatterError) -> (json: Data, body: String) {
        let (yaml, body) = try lines(of: normalizingLineEndings(text))
        let value = try convert(yaml)
        do {
            return (try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), body)
        } catch {
            throw .invalidYAML(line: 2, message: "the front matter cannot be written as JSON: \(error)")
        }
    }

    /// `text` with every `\r\n` and lone `\r` turned into `\n`. (Swift reads `\r\n` as one `Character`, so a search
    /// for `"\n"` would not find it.)
    static func normalizingLineEndings(_ text: String) -> String {
        guard text.unicodeScalars.contains("\r") else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The YAML between the two rule lines and the text after the closing one, in `text` with `\n` line endings.
    private static func lines(of text: String) throws(FrontMatterError) -> (yaml: String, body: String) {
        func isRule(_ line: Substring) -> Bool {
            line == "---"
        }
        guard let firstEnd = text.firstIndex(of: "\n"), isRule(text[..<firstEnd]) else {
            throw text == "---" ? .missingClosing : .missingOpening
        }
        var lineStart = text.index(after: firstEnd)
        while lineStart < text.endIndex {
            let lineEnd = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            if isRule(text[lineStart..<lineEnd]) {
                let yaml = String(text[text.index(after: firstEnd)..<lineStart])
                let body = lineEnd < text.endIndex ? String(text[text.index(after: lineEnd)...]) : ""
                return (yaml, body)
            }
            guard lineEnd < text.endIndex else { break }
            lineStart = text.index(after: lineEnd)
        }
        throw .missingClosing
    }

    // MARK: - YAML to JSON

    /// The YAML's first line is the file's second.
    private static let lineOffset = 1

    private static func convert(_ yaml: String) throws(FrontMatterError) -> Any {
        let parser: Parser
        let root: Node?
        do {
            parser = try Parser(yaml: yaml, resolver: .basic, constructor: .default)
            root = try parser.singleRoot()
        } catch let error as YamlError {
            throw invalid(error, in: yaml)
        } catch {
            throw .invalidYAML(line: 2, message: "\(error)")
        }
        // The parser holds the anchors strongly; the nodes hold them weakly.
        return try withExtendedLifetime(parser) { () throws(FrontMatterError) -> Any in
            guard let root, case .mapping = root else {
                throw .notAMapping(line: root?.mark.map { $0.line + lineOffset } ?? 2)
            }
            var converter = Converter(lines: yaml.split(separator: "\n", omittingEmptySubsequences: false))
            let value = try converter.value(of: root)
            if let problem = converter.problems.first(where: { $0.feature == "alias" }) ?? converter.problems.first {
                throw .unsupportedYAML(line: problem.line, feature: problem.feature)
            }
            return value
        }
    }

    private static func invalid(_ error: YamlError, in yaml: String) -> FrontMatterError {
        switch error {
        case .scanner(let context, let problem, let mark, _), .parser(let context, let problem, let mark, _),
            .composer(let context, let problem, let mark, _):
            let message = [context?.text, problem].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            return .invalidYAML(line: mark.line + lineOffset, message: message)
        case .duplicatedKeysInMapping(let duplicates, let context):
            // Yams marks the first occurrence of the first duplicated key, in sorted order.
            return .invalidYAML(line: context.mark.line + lineOffset, message: duplicateKeysMessage(duplicates))
        case .reader(let problem, let offset, _, _):
            let line = offset.map { yaml.utf8.prefix($0).count { $0 == 0x0A } + 1 } ?? 1
            return .invalidYAML(line: line + lineOffset, message: problem)
        default:
            return .invalidYAML(line: 2, message: "\(error)")
        }
    }

    static func duplicateKeysMessage(_ keys: [String]) -> String {
        let quoted = keys.map { "'\($0)'" }
        switch quoted.count {
        case 0: return "a key appears more than once in one mapping"
        case 1: return "the key \(quoted[0]) appears more than once in one mapping"
        default:
            let list = quoted.dropLast().joined(separator: ", ") + " and " + quoted[quoted.count - 1]
            return "the keys \(list) each appear more than once in one mapping"
        }
    }

    /// Converts nodes to JSON values in document order, noting every unsupported feature it meets.
    private struct Converter {
        let lines: [Substring]
        var problems: [(line: Int, feature: String)] = []
        /// The anchors met so far; meeting a node with one again means an alias repeated it.
        var anchors: Set<ObjectIdentifier> = []
        /// The YAML line of the last node met, where the search for an alias's own line starts.
        var lastLine = 1

        init(lines: [Substring]) {
            self.lines = lines
        }

        mutating func value(of node: Node) throws(FrontMatterError) -> Any {
            let line = node.mark?.line ?? lastLine
            if let anchor = node.anchor {
                if !anchors.insert(ObjectIdentifier(anchor)).inserted {
                    // An alias: the parser repeats the anchored node, with the anchor's position.
                    problems.append((aliasLine(anchor.rawValue) + lineOffset, "alias"))
                    return NSNull()
                }
                problems.append((line + lineOffset, "anchor"))
            }
            lastLine = line
            if hasExplicitTag(node) {
                problems.append((line + lineOffset, "tag"))
            }
            switch node {
            case .scalar(let scalar):
                return try value(of: scalar, line: line)
            case .sequence(let sequence):
                var values: [Any] = []
                for element in sequence {
                    values.append(try value(of: element))
                }
                return values
            case .mapping(let mapping):
                var object: [String: Any] = [:]
                for (keyNode, valueNode) in mapping {
                    // Yams refuses a key that appears twice before this runs (`duplicatedKeysInMapping`).
                    let key = try self.key(keyNode)
                    object[key] = try value(of: valueNode)
                }
                return object
            case .alias:
                problems.append((line + lineOffset, "alias"))
                return NSNull()
            }
        }

        private mutating func key(_ node: Node) throws(FrontMatterError) -> String {
            let yamlLine = node.mark?.line ?? lastLine
            let line = yamlLine + lineOffset
            guard case .scalar(let scalar) = node else {
                throw .invalidYAML(line: line, message: "a key must be a plain or quoted scalar")
            }
            if let anchor = node.anchor {
                if anchors.insert(ObjectIdentifier(anchor)).inserted {
                    problems.append((line, "anchor"))
                } else {
                    problems.append((aliasLine(anchor.rawValue) + lineOffset, "alias"))
                }
            }
            lastLine = yamlLine
            if hasExplicitTag(node) {
                problems.append((line, "tag"))
            }
            if scalar.style == .plain, scalar.string == "<<" {
                problems.append((line, "merge key"))
            }
            return scalar.string
        }

        /// Whether the node was written with a tag: the source shows `!` where the node starts, or after its anchor.
        /// (The parser's stored tags cannot tell: comparing nodes resolves an untagged node's tag in place.)
        private func hasExplicitTag(_ node: Node) -> Bool {
            guard let mark = node.mark, let rest = source(at: mark) else { return false }
            if rest.hasPrefix("!") { return true }
            guard rest.hasPrefix("&") else { return false }
            let afterAnchor = rest.dropFirst().drop { !$0.isWhitespace }.drop { $0 == " " || $0 == "\t" }
            return afterAnchor.hasPrefix("!")
        }

        /// The rest of the source line from `mark` (1-based line and column, counted in Unicode scalars).
        private func source(at mark: Mark) -> String? {
            guard mark.line >= 1, mark.line <= lines.count else { return nil }
            let scalars = lines[mark.line - 1].unicodeScalars
            guard mark.column >= 1, mark.column <= scalars.count else { return nil }
            let start = scalars.index(scalars.startIndex, offsetBy: mark.column - 1)
            return String(scalars[start...])
        }

        /// The first line from the last node met on that holds `*name` as an alias token.
        private func aliasLine(_ name: String) -> Int {
            let pattern = "*" + name
            for index in max(lastLine - 1, 0)..<lines.count {
                var rest = lines[index][...]
                while let range = rest.range(of: pattern) {
                    let after = rest[range.upperBound...].first
                    if after.map({ !Anchor.is_cyamlAlpha(String($0)) }) ?? true {
                        return index + 1
                    }
                    rest = rest[range.upperBound...]
                }
            }
            return lastLine
        }

        private func value(of scalar: Node.Scalar, line: Int) throws(FrontMatterError) -> Any {
            guard scalar.style == .plain else { return scalar.string }
            let text = scalar.string
            switch text {
            case "", "~", "null", "Null", "NULL": return NSNull()
            case "true", "True", "TRUE": return true
            case "false", "False", "FALSE": return false
            default: break
            }
            // Every number below starts with one of these. Most scalars are words, and building the expressions for
            // each took most of the time a playbook takes to load.
            guard let first = text.utf8.first, "+-.0123456789".utf8.contains(first) else { return text }
            if text.wholeMatch(of: /[-+]?[0-9]+/) != nil {
                guard let integer = Int(text) else { throw outOfRange(text, line: line) }
                return integer
            }
            if text.wholeMatch(of: /0o[0-7]+/) != nil {
                guard let integer = Int(text.dropFirst(2), radix: 8) else { throw outOfRange(text, line: line) }
                return integer
            }
            if text.wholeMatch(of: /0x[0-9a-fA-F]+/) != nil {
                guard let integer = Int(text.dropFirst(2), radix: 16) else { throw outOfRange(text, line: line) }
                return integer
            }
            if text.wholeMatch(of: /[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?/) != nil,
                let number = Double(text), number.isFinite
            {
                return number
            }
            if text.wholeMatch(of: /[-+]?\.(inf|Inf|INF)|\.(nan|NaN|NAN)/) != nil
                || text.wholeMatch(of: /[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?/) != nil
            {
                throw .invalidYAML(
                    line: line + lineOffset, message: "'\(text)' is not a finite number, and JSON has no other kind")
            }
            return text
        }

        private func outOfRange(_ text: String, line: Int) -> FrontMatterError {
            .invalidYAML(line: line + lineOffset, message: "the integer '\(text)' is out of range")
        }
    }
}
