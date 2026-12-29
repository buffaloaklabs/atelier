import AtelierCore
import Foundation

/// The words around deleting a layout and getting it back (decisions 2093 to 2095).
public enum LayoutDeletionText {
    /// "Delete the layout “cozy”?"
    public static func question(_ name: String) -> String { "Delete the layout “\(name)”?" }

    /// Under the question: where the layout goes, both ways back, and what does not come back.
    public static let note =
        "The layout moves to the Trash. To get it back, click Undo right after, or put it back from the Trash and choose "
        + "\(restoreCommand) from the Layout menu. Its history and stars come back with it. Its budgets and pinned products don't."

    public static let restoreCommand = "Restore a Deleted Layout…"

    /// The notice after a deletion, over its Undo, with the name to look for in the Trash: a renamed layout's file keeps
    /// its first name.
    public static func deleted(_ removed: RemovedVariant) -> String {
        let name = removed.info.displayName
        guard removed.movedTo != nil || removed.contents != nil else {
            return "“\(name)” was removed. Its file was already gone, so it can't be brought back."
        }
        let file = removed.movedTo ?? URL(fileURLWithPath: removed.info.file)
        return "“\(name)” was moved to the Trash as \(file.lastPathComponent)."
    }

    public static func notBroughtBack(_ name: String, why: String) -> String {
        "“\(name)” was not brought back. \(why)"
    }

    // MARK: The sheet

    public static let sheetTitle = "Restore a Deleted Layout"
    public static let sheetNote = "These layouts are in this room's folder but not in the room."

    /// "9 items, made December 5, 2026".
    public static func detail(
        _ unlisted: UnlistedLayout, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let count = unlisted.layout.items.count
        let items = count == 0 ? "Empty" : count == 1 ? "1 item" : "\(count) items"
        var style = Date.FormatStyle(date: .long, time: .shortened, locale: locale)
        style.timeZone = timeZone
        return "\(items), made \(unlisted.info.createdAt.formatted(style))"
    }

    /// The line for files that cannot be offered; `nil` with none.
    public static func unusable(_ count: Int) -> String? {
        switch count {
        case ...0: nil
        case 1: "1 more file there can't be read, or doesn't fit the room as it is now."
        default: "\(count) more files there can't be read, or don't fit the room as it is now."
        }
    }
}
