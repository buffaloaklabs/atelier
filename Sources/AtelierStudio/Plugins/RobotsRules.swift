import Foundation

/// A host's `robots.txt`, as it applies to a crawler that names no product token: the `*` group's `Allow` and
/// `Disallow` lines, the longest matching rule winning and an `Allow` winning a tie (RFC 9309). `*` matches any run of
/// characters and a final `$` the end of the path. `Sitemap` lines, which belong to no group, are kept as written.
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

    /// The rules of a `robots.txt` body.
    init(parsing text: String) {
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
                        Rule(allow: pair[0].lowercased() == "allow", pattern: pair[1]))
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
        var best: (length: Int, allow: Bool)?
        for rule in rules where Self.matches(rule.pattern, path) {
            let length = rule.pattern.count
            if best == nil || length > best!.length || (length == best!.length && rule.allow) {
                best = (length, rule.allow)
            }
        }
        return best?.allow ?? true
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
