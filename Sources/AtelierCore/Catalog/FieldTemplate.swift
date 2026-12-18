import Foundation

/// A field mapping's `template` (decision 1100): fixed text with `{<path>}` placeholders, each a column name or a
/// record path as `column` takes, and `{{` and `}}` for literal braces. It builds an address, such as a product page
/// from a feed that gives only a handle: `https://shop.example.com/products/{handle}`.
public struct FieldTemplate: Sendable, Equatable {
    /// A piece of the template, in order.
    public enum Part: Sendable, Equatable {
        case literal(String)
        case placeholder(String)
    }

    /// Why a template does not read.
    public enum ParseError: Error, Sendable, Equatable, CustomStringConvertible {
        /// A `{` with no `}` to close it, a `{` inside a placeholder, or a `}` with no `{` before it.
        case unbalanced
        /// A `{}` naming no path.
        case emptyPlaceholder

        public var description: String {
            switch self {
            case .unbalanced: "has a brace with no partner; write {{ or }} for a literal brace"
            case .emptyPlaceholder: "has a placeholder that names no path"
            }
        }
    }

    /// The characters a filled value keeps as they are: RFC 3986's unreserved ones. Every other character is
    /// percent-encoded, so a value can never add a `/`, `?`, `#`, `@` or `%` of its own.
    public static let unencoded = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public let parts: [Part]

    public init(_ text: String) throws(ParseError) {
        var parts: [Part] = []
        var literal = ""
        var characters = text.makeIterator()
        var pending: Character? = characters.next()
        func advance() -> Character? {
            let current = pending
            pending = characters.next()
            return current
        }
        while let character = advance() {
            switch character {
            case "{":
                if pending == "{" {
                    _ = advance()
                    literal.append("{")
                    continue
                }
                var name = ""
                var closed = false
                while let inner = advance() {
                    if inner == "}" {
                        closed = true
                        break
                    }
                    if inner == "{" { throw .unbalanced }
                    name.append(inner)
                }
                guard closed else { throw .unbalanced }
                guard !name.isEmpty else { throw .emptyPlaceholder }
                if !literal.isEmpty { parts.append(.literal(literal)) }
                literal = ""
                parts.append(.placeholder(name))
            case "}":
                guard pending == "}" else { throw .unbalanced }
                _ = advance()
                literal.append("}")
            default:
                literal.append(character)
            }
        }
        if !literal.isEmpty { parts.append(.literal(literal)) }
        self.parts = parts
    }

    /// Each placeholder's path, in order, repeats included.
    public var placeholders: [String] {
        parts.compactMap { if case .placeholder(let name) = $0 { name } else { nil } }
    }

    /// The text before the first placeholder, braces unescaped.
    public var literalPrefix: String {
        var prefix = ""
        for part in parts {
            guard case .literal(let text) = part else { break }
            prefix += text
        }
        return prefix
    }

    /// The template with each placeholder replaced by `value(path)`, percent-encoded as a URL path segment; `nil`
    /// when any placeholder has no value.
    public func filled(_ value: (String) -> String?) -> String? {
        var out = ""
        for part in parts {
            switch part {
            case .literal(let text): out += text
            case .placeholder(let name):
                guard let text = value(name), let encoded = Self.encoded(text) else { return nil }
                out += encoded
            }
        }
        return out
    }

    /// `text` percent-encoded as a URL path segment, keeping only unreserved characters; `nil` for `.` and `..`, the
    /// two segments that would move along the path.
    public static func encoded(_ text: String) -> String? {
        guard text != "." && text != ".." else { return nil }
        return text.addingPercentEncoding(withAllowedCharacters: unencoded)
    }
}
