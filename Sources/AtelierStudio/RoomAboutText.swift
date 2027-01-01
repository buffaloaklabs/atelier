import AtelierCore

/// The words around what is written about a room (decision 2152).
public enum RoomAboutText {
    public static let title = "About This Room"
    public static let placeholder =
        "Who uses this room, how, and what they need. For example: A reading room for two adults and a large dog. "
        + "Nothing breakable within the dog's reach, and a clear floor by the window."
    public static let caption =
        "Included whenever Drawing Room asks a model about this room: designs, critiques, your requests to the "
        + "designer and changes you ask for in the headset. The rules, scores and plans do not read it."
    public static let changedElsewhere =
        "This was changed on another Mac while you were writing, so nothing was saved yet. Save again to replace it "
        + "with yours."
    public static let notSaved = "The room could not be saved with this text."

    /// The button that opens the sheet.
    public static func button(_ about: String?) -> String { about == nil ? "Write…" : "Edit…" }

    /// What the sheet says when `text` is too long to save; `nil` when it is not.
    public static func tooLong(_ text: String) -> String? {
        let over = (RoomAbout.tidied(text)?.count ?? 0) - RoomAbout.maximumLength
        guard over > 0 else { return nil }
        return "\(over) \(over == 1 ? "character" : "characters") too long. The most is \(RoomAbout.maximumLength)."
    }
}
