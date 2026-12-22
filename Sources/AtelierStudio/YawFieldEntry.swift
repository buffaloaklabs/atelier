import Foundation

/// The inspector's yaw field's bookkeeping (decision 1398): the item a typed yaw is for, set when the text is first
/// edited away from what the field was filled with, so Return, leaving the field, selecting another item and the
/// section disappearing all send it to that item, never to the one selected by then, and only once.
///
/// The score card's note field keeps its text the same way (decision 1247). Its `item` is the layout's
/// `StudioModel.key`, and what is typed is the rating's note.
public struct YawFieldEntry: Sendable, Equatable {
    /// A typed yaw and the item it was typed for.
    public struct Submission: Sendable, Equatable {
        public var itemID: String
        public var text: String

        public init(itemID: String, text: String) {
            self.itemID = itemID
            self.text = text
        }
    }

    /// The text the field was last filled with.
    public private(set) var filled = ""
    /// The item the text was typed for, once it was edited; `nil` before.
    public private(set) var typedFor: String?

    public init() {}

    /// The field shows `text`, an item's yaw; anything typed and not taken is dropped.
    public mutating func fill(_ text: String) {
        filled = text
        typedFor = nil
    }

    /// The field's text changed to `text` while `item` was shown: the first change away from the filled text names
    /// the item it is for.
    public mutating func edited(_ text: String, item: String) {
        guard typedFor == nil, text != filled else { return }
        typedFor = item
    }

    /// The typed `text` with the item it was typed for, once; `nil` when nothing was typed.
    public mutating func take(_ text: String) -> Submission? {
        guard let id = typedFor else { return nil }
        typedFor = nil
        return Submission(itemID: id, text: text)
    }
}
