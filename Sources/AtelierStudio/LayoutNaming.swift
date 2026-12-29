import Foundation

/// The names of layouts a person adds (decision 1863).
public enum LayoutNaming {
    /// The longest name: a layout file's stem.
    public static let maximumLength = 80

    /// Under Delete Layout…'s question (decision 2068).
    public static let deletionNote = "This can't be undone. To keep a copy, cancel and choose Duplicate Layout… first."

    /// A free name for a copy of the layout `source`, "good copy", or for an empty one, "new layout", then with 2, 3, …
    /// A copy of a copy counts on from it rather than reading "good copy copy".
    public static func suggestion(copying source: String?, taken: [String]) -> String {
        let used = Set(taken.map { $0.lowercased() })
        var base = "new layout"
        if let source {
            var stem = source[...]
            if let range = stem.range(of: #" copy( \d+)?$"#, options: .regularExpression) {
                stem = stem[..<range.lowerBound]
            }
            base = "\(stem.prefix(maximumLength - 10)) copy"
        }
        var name = base
        var number = 1
        while used.contains(name.lowercased()) {
            number += 1
            name = "\(base) \(number)"
        }
        return name
    }

    /// The name as saved: no space or line break at either end.
    public static func trimmed(_ name: String) -> String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Why `name` cannot be used, in words; `nil` when it can. An empty name says nothing, the button being off.
    public static func problem(with name: String, taken: [String]) -> String? {
        let name = trimmed(name)
        if name.count > maximumLength { return "A layout's name has at most \(maximumLength) characters." }
        if taken.contains(where: { $0.lowercased() == name.lowercased() }) {
            return "This room already has a layout named “\(name)”."
        }
        return nil
    }
}
