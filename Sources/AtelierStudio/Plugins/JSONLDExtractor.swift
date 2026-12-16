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

    /// Whether a script tag's attributes say `type="application/ld+json"`, in any quoting.
    private static func isJSONLD(_ attributes: String) -> Bool {
        guard let type = attributes.range(of: "type") else { return false }
        let rest = attributes[type.upperBound...].drop { $0 == " " || $0 == "=" || $0 == "\"" || $0 == "'" }
        return rest.hasPrefix("application/ld+json")
    }
}
