import Foundation

/// A problem in a playbook file or a profile, naming the file and, where there is one, the line.
public enum PlaybookError: Error, Equatable, CustomStringConvertible {
    /// The front matter is missing, unclosed, not a mapping, not YAML, or uses YAML the reader refuses; for a playbook
    /// file, also front matter its fields do not allow.
    case frontMatter(path: String, line: Int, message: String)
    /// A line in the body is not what its place allows.
    case invalidEntry(path: String, line: Int, message: String)
    /// The profile breaks its schema or its validation.
    case invalidProfile(path: String, issues: [ValidationIssue])
    /// The file or directory cannot be read.
    case unreadable(path: String, message: String)
    /// A second profile in one directory has the ID of one read before it.
    case duplicateProfileID(path: String, id: String)
    /// A profile of a living designer is in the shipped playbook; it may live only in the owner's override.
    case livingDesignerShipped(path: String)
    /// The personal profile's `kind` is not `personal`.
    case personalProfileKind(path: String)
    /// The playbook's text breaks its lint: a number in an entry, or a placeholder or rule that does not exist. Each
    /// finding names its file, and its line where the entry came from a playbook file.
    case lint([PlaybookLintFinding])

    public var description: String {
        switch self {
        case .frontMatter(let path, let line, let message), .invalidEntry(let path, let line, let message):
            "\(path):\(line): \(message)"
        case .invalidProfile(let path, let issues):
            ([path + ":"] + issues.map { "  \($0)" }).joined(separator: "\n")
        case .unreadable(let path, let message):
            "\(path): cannot be read: \(message)"
        case .duplicateProfileID(let path, let id):
            "\(path): a profile with ID '\(id)' was already read from this directory; each profile needs its own ID"
        case .livingDesignerShipped(let path):
            "\(path): a profile of a living designer may not ship with the playbook; keep it in the override, "
                + "under ATELIER_DATA_DIR/playbook/profiles/"
        case .personalProfileKind(let path):
            "\(path): the personal profile must have kind 'personal'"
        case .lint(let findings):
            findings.map(\.description).joined(separator: "\n")
        }
    }
}
