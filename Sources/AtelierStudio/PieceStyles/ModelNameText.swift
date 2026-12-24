import Foundation

/// A model's registry name as a person reads it (decision 1399). Words only: what is stored and what is called keep the
/// registry name.
public enum ModelNameText {
    /// How each model family Drawing Room knows is written, up to its version or its first word.
    private static let families = ["claude": "Claude ", "gpt": "GPT-", "gemini": "Gemini "]

    /// "Claude Sonnet 5.5" for `claude-code:claude-sonnet-5-5`, "GPT-6 Astra" for `codex:gpt-6-astra`: the vendor's
    /// prefix and a trailing release date dropped, words capitalized, and a version's numbers joined with points. A
    /// name of another shape, such as `pcc`, is given back as it is.
    public static func readable(_ name: String) -> String {
        let id = name.split(separator: ":", maxSplits: 1).last.map(String.init) ?? name
        var parts = id.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard let family = families[parts.removeFirst()] else { return name }
        if let last = parts.last, last.count == 8, isNumber(last) { parts.removeLast() }
        guard parts.contains(where: isNumber), parts.allSatisfy({ isNumber($0) || isWord($0) }) else { return name }
        var words: [String] = []
        var afterNumber = false
        for part in parts {
            if isNumber(part), afterNumber {
                words[words.count - 1] += ".\(part)"
            } else {
                words.append(part.capitalized)
            }
            afterNumber = isNumber(part)
        }
        return family + words.joined(separator: " ")
    }

    /// `name` in a list with `names` (decision 1495): in words, followed by its vendor's prefix when another of them
    /// reads the same, as "Claude Sonnet 5.5 (claude-api)".
    public static func readable(_ name: String, among names: [String]) -> String {
        let words = readable(name)
        guard let prefix = name.split(separator: ":", maxSplits: 1).first, words != name,
            names.contains(where: { $0 != name && readable($0) == words })
        else { return words }
        return "\(words) (\(prefix))"
    }

    private static func isNumber(_ text: String) -> Bool {
        text.first?.isASCII == true && text.first?.isNumber == true
            && text.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
    }

    private static func isWord(_ text: String) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isLetter }
    }
}
