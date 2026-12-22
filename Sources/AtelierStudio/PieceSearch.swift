import AtelierCore
import Foundation

/// The search field over the sidebar's PIECES (decision 1416): which pieces a typed text keeps.
public enum PieceSearch {
    /// The words of `text`; none when it is blank, which keeps every piece.
    public static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Whether `piece` holds every word of `text` in its name, its maker or its kind in words, in any order and
    /// ignoring case and accents.
    public static func matches(_ piece: Piece, _ text: String) -> Bool {
        let fields = [piece.name, piece.maker ?? "", ItemFactory.words(piece.kind)]
        return words(text).allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
    }

    /// What the list says when it is empty.
    public static func emptyText(_ text: String, chosenOnly: Bool) -> String {
        let query = words(text).joined(separator: " ")
        let what = chosenOnly ? "No chosen pieces" : "No pieces"
        return query.isEmpty ? "\(what) yet." : "\(what) match “\(query)”."
    }
}
