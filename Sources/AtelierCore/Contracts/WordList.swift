import Foundation

/// Words listed as a person lists them.
enum WordList {
    /// "a", "a and b", "a, b and c"; empty for none.
    static func and(_ words: [String]) -> String {
        guard words.count > 1, let last = words.last else { return words.first ?? "" }
        return "\(words.dropLast().joined(separator: ", ")) and \(last)"
    }
}
