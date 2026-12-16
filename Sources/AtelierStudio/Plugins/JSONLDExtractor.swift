import Foundation

/// The JSON-LD blocks of an HTML page, found by scanning for `<script type="application/ld+json">` (decision 943). No
/// HTML is parsed into a tree, no script runs and nothing is loaded; a block is text that is read as JSON afterward.
enum JSONLDExtractor {
    /// The most blocks read from one page, and the longest one, in characters.
    static let maximumBlocks = 20
    static let maximumBlockLength = 2_000_000

    static func blocks(in html: String) -> [String] {
        var blocks: [String] = []
        var cursor = html.startIndex
        while blocks.count < maximumBlocks,
            let open = html.range(of: "<script", options: .caseInsensitive, range: cursor..<html.endIndex),
            let tagEnd = html[open.upperBound...].firstIndex(of: ">")
        {
            let tag = html[open.upperBound..<tagEnd].lowercased()
            let contentStart = html.index(after: tagEnd)
            guard let close = html.range(of: "</script", options: .caseInsensitive, range: contentStart..<html.endIndex)
            else { break }
            cursor = close.upperBound
            guard isJSONLD(tag) else { continue }
            let text = html[contentStart..<close.lowerBound]
            guard text.count <= maximumBlockLength else { continue }
            blocks.append(String(text).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return blocks
    }

    /// Whether a script tag's `type` attribute, matched by its whole name and not by a name that contains it (`data-type`,
    /// `itemtype`), is `application/ld+json`, in any quoting.
    private static func isJSONLD(_ attributes: String) -> Bool {
        var rest = Substring(attributes)
        while !rest.isEmpty {
            rest = rest.drop { $0.isWhitespace || $0 == "/" }
            let name = rest.prefix { !$0.isWhitespace && $0 != "=" && $0 != "/" }
            rest = rest.dropFirst(name.count).drop { $0.isWhitespace }
            var value = Substring("")
            if rest.first == "=" {
                rest = rest.dropFirst().drop { $0.isWhitespace }
                if let quote = rest.first, quote == "\"" || quote == "'" {
                    value = rest.dropFirst().prefix { $0 != quote }
                    rest = rest.dropFirst(value.count + 2)
                } else {
                    value = rest.prefix { !$0.isWhitespace }
                    rest = rest.dropFirst(value.count)
                }
            }
            if name == "type" { return value.trimmingCharacters(in: .whitespaces) == "application/ld+json" }
            if name.isEmpty { rest = rest.dropFirst() }
        }
        return false
    }
}
