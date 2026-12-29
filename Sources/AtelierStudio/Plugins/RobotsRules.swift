import Foundation

/// A host's `robots.txt`, as it applies to a crawler that names no product token: the `*` group's `Allow` and
/// `Disallow` lines, the longest matching rule winning and an `Allow` winning a tie (RFC 9309). `*` matches any run of
/// characters and a final `$` the end of the path. A rule and a path are compared in one spelling, however each is
/// escaped (decision 1591). `Sitemap` lines, which belong to no group, are kept as written.
struct RobotsRules: Sendable, Equatable {
    private struct Rule: Equatable {
        var allow: Bool
        var pattern: String
    }

    private var rules: [Rule]
    /// The addresses of the file's `Sitemap` lines, in order, each once.
    private(set) var sitemaps: [String] = []

    static let allowAll = RobotsRules(rules: [])
    static let refuseAll = RobotsRules(rules: [Rule(allow: false, pattern: "/")])

    /// The most bytes of a `robots.txt` read.
    static let maximumBytes = 500_000

    /// What a `robots.txt` answer means, as the crawler reads it (decisions 943 and 1152): a 200 is parsed (its first
    /// `maximumBytes`), a 404 or 410 allows everything, and any other status is `nil`, which allows nothing.
    static func reading(status: Int, body: Data) -> RobotsRules? {
        switch status {
        case 200: RobotsRules(parsing: String(decoding: body.prefix(maximumBytes), as: UTF8.self))
        case 404, 410: .allowAll
        default: nil
        }
    }

    /// The `robots.txt` address of `url`'s host: the same scheme, host and port, the path `/robots.txt`, no query.
    static func address(for url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = "/robots.txt"
        components.query = nil
        components.fragment = nil
        return components.url
    }

    /// The rules of a `robots.txt` body. A byte order mark before the first line is no part of it (decision 1975).
    init(parsing text: String) {
        let text = text.hasPrefix("\u{FEFF}") ? text.dropFirst() : text[...]
        var groups: [(agents: [String], rules: [Rule])] = []
        var inAgents = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            let pair = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard pair.count == 2 else { continue }
            switch pair[0].lowercased() {
            case "user-agent":
                if inAgents, !groups.isEmpty {
                    groups[groups.count - 1].agents.append(pair[1].lowercased())
                } else {
                    groups.append(([pair[1].lowercased()], []))
                }
                inAgents = true
            case "allow", "disallow":
                inAgents = false
                guard !groups.isEmpty else { continue }
                // An empty Disallow allows everything and is no rule at all.
                if !pair[1].isEmpty {
                    groups[groups.count - 1].rules.append(
                        Rule(allow: pair[0].lowercased() == "allow", pattern: Self.normalized(rule: pair[1])))
                }
            case "sitemap":
                inAgents = false
                if !pair[1].isEmpty, !sitemaps.contains(pair[1]) { sitemaps.append(pair[1]) }
            default: inAgents = false
            }
        }
        rules = groups.filter { $0.agents.contains("*") }.flatMap(\.rules)
    }

    private init(rules: [Rule]) { self.rules = rules }

    /// The path a rule is matched against for `url`: its percent-encoded path, `/` when empty, with its query.
    static func path(of url: URL) -> String {
        let encodedPath = url.path(percentEncoded: true)
        return (encodedPath.isEmpty ? "/" : encodedPath) + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
    }

    /// Whether the crawler may fetch `path` (with its query, as the URL gives it).
    func allows(_ path: String) -> Bool {
        let path = Self.normalized(path: path)
        var best: (length: Int, allow: Bool)?
        for rule in rules where Self.matches(rule.pattern, path) {
            let length = rule.pattern.count
            if best == nil || length > best!.length || (length == best!.length && rule.allow) {
                best = (length, rule.allow)
            }
        }
        return best?.allow ?? true
    }

    /// A rule's pattern in the one spelling: `escaped`, with each `*` and a final `$` kept as the wildcards they are.
    private static func normalized(rule: String) -> String {
        let anchored = rule.hasSuffix("$")
        let body = anchored ? String(rule.dropLast()) : rule
        let pieces = body.split(separator: "*", omittingEmptySubsequences: false).map { escaped(String($0)) }
        return pieces.joined(separator: "*") + (anchored ? "$" : "")
    }

    /// A path, with its query, in the one spelling: `escaped`, its `.` and `..` segments resolved (RFC 3986, 5.2.4).
    private static func normalized(path: String) -> String {
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let query = parts.count > 1 ? "?" + escaped(parts[1]) : ""
        let segments = escaped(parts.first ?? "").split(separator: "/", omittingEmptySubsequences: false)
        guard segments.contains(".") || segments.contains("..") else {
            return segments.joined(separator: "/") + query
        }
        var kept: [Substring] = []
        for (index, segment) in segments.enumerated() {
            let isLast = index == segments.count - 1
            switch segment {
            case ".": if isLast { kept.append("") }
            case "..":
                if kept.count > 1 { kept.removeLast() }
                if isLast { kept.append("") }
            default: kept.append(segment)
            }
        }
        return kept.joined(separator: "/") + query
    }

    /// `text` with one spelling for each character (RFC 9309, 2.2.2, and RFC 3986, 6.2.2): an escaped letter, digit,
    /// `-`, `.`, `_` or `~` written out, any other escape in capitals and kept (`%2F` is not `/`), and a `*`, a `$` and
    /// whatever a web address may not hold as it is escaped.
    private static func escaped(_ text: String) -> String {
        func isUnreserved(_ byte: UInt8) -> Bool {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"),
                UInt8(ascii: "~"):
                true
            default: false
            }
        }
        func hex(_ byte: UInt8) -> String {
            let digits = String(byte, radix: 16, uppercase: true)
            return "%" + (digits.count == 1 ? "0" : "") + digits
        }
        let written = Set("!&'()+,;=:@/?[]#".utf8)
        let bytes = Array(text.utf8)
        var result = ""
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "%"), index + 2 < bytes.count,
                let high = Character(Unicode.Scalar(bytes[index + 1])).hexDigitValue,
                let low = Character(Unicode.Scalar(bytes[index + 2])).hexDigitValue
            {
                let value = UInt8(high * 16 + low)
                result += isUnreserved(value) ? String(Character(Unicode.Scalar(value))) : hex(value)
                index += 3
                continue
            }
            result += isUnreserved(byte) || written.contains(byte) ? String(Character(Unicode.Scalar(byte))) : hex(byte)
            index += 1
        }
        return result
    }

    private static func matches(_ pattern: String, _ path: String) -> Bool {
        var pattern = Substring(pattern)
        let anchored = pattern.hasSuffix("$")
        if anchored { pattern = pattern.dropLast() }
        let pieces = pattern.split(separator: "*", omittingEmptySubsequences: false).map(String.init)
        var position = path.startIndex
        for (index, piece) in pieces.enumerated() {
            if index == 0 {
                guard path.hasPrefix(piece) else { return false }
                position = path.index(position, offsetBy: piece.count)
            } else if piece.isEmpty {
                continue
            } else {
                guard let found = path.range(of: piece, range: position..<path.endIndex) else { return false }
                position = found.upperBound
            }
        }
        if anchored {
            // With no `*` the pattern is the whole path; with one, its last piece must end the path.
            if pieces.count == 1 { return path == pieces[0] }
            if pieces.last?.isEmpty == true { return true }
            return path.hasSuffix(pieces.last ?? "")
        }
        return true
    }
}
