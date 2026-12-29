import Foundation

/// The words around an import: choosing a file, and finding the way back to the rest of it (decisions 2060 and 2061).
public enum ImportText {
    /// Over the open panel of File > Import….
    public static let panel =
        "Choose a MagicPlan plan.xml, the folder holding it, or a capture file. To update rooms already in the house, "
        + "choose the newer plan. No room changes until you review it."

    /// The help of the + beside IMPORTS.
    public static let addHelp =
        "Import a MagicPlan plan.xml, its folder, or a capture file, to add rooms or update those already in the house."

    /// A room's menu item, which opens the same panel.
    public static let updateItem = "Update from a Newer Plan…"

    /// Over the panel that item opens.
    public static func updatePanel(_ room: String) -> String {
        "Choose the newer MagicPlan plan.xml, or the folder holding it. \(room) does not change until you review the update."
    }

    /// The plan was read, and no room in it is `room` as far as Drawing Room can tell.
    public static func noMatch(_ room: String) -> String {
        "Drawing Room can't tell which room of this plan is \(room). Select it in the list, then choose Update a Room…."
    }

    public static let findBuiltInsHelp =
        "Look for cabinets and other built-ins in the plan this room came from. For a newer plan, choose "
        + "Update from a Newer Plan…."

    /// Over a room's FILL IN list that was reached from an import.
    public static let back = "Back to Import"

    public static func backHelp(_ source: String) -> String { "Show the other rooms of \(source)" }

    /// Beside `back`: "3 more rooms of plan.xml can be updated."; `nil` with none.
    public static func moreToUpdate(_ count: Int, source: String) -> String? {
        guard count > 0 else { return nil }
        return "\(count) more \(count == 1 ? "room" : "rooms") of \(source) can be updated."
    }

    /// Under the furniture of an import that has no kind here.
    public static let noMatchingKind =
        "Drawing Room doesn't know what these are, so it leaves them out. To add one, choose New Piece… under Pieces."
}
