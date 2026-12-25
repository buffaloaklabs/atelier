import AtelierCore
import Foundation

/// The inspector's Width, Depth and Height fields' bookkeeping (decision 1644), a `YawFieldEntry` for each: which item
/// a typed size is for, so Return, leaving the field, selecting another item and the section disappearing all send it
/// to that item, once.
public struct SizeFieldEntry: Sendable, Equatable {
    public enum Dimension: Int, CaseIterable, Sendable {
        case width, depth, height
    }

    /// The dimensions typed for one item; `nil` for one left as it was.
    public struct Submission: Sendable, Equatable {
        public var itemID: String
        public var width: String?
        public var depth: String?
        public var height: String?

        public init(itemID: String, width: String? = nil, depth: String? = nil, height: String? = nil) {
            self.itemID = itemID
            self.width = width
            self.depth = depth
            self.height = height
        }
    }

    private var texts = ["", "", ""]
    private var entries = [YawFieldEntry(), YawFieldEntry(), YawFieldEntry()]

    public init() {}

    /// What the field shows.
    public func text(_ dimension: Dimension) -> String { texts[dimension.rawValue] }

    /// Whether the field holds text typed and not sent.
    public func isTyped(_ dimension: Dimension) -> Bool { entries[dimension.rawValue].typedFor != nil }

    /// The fields show `size`, all but one being typed in, which keeps its text: a width sent on leaving its field may
    /// land while the depth is typed.
    public mutating func fill(_ size: ItemSize) {
        for (dimension, meters) in zip(Dimension.allCases, [size.width, size.depth, size.height])
        where !isTyped(dimension) {
            let text = Length.feetAndInches(meters)
            texts[dimension.rawValue] = text
            entries[dimension.rawValue].fill(text)
        }
    }

    /// The field's text changed to `text` while `item` was shown. The text it already holds is no change: a field may
    /// set it again as editing ends, after it was sent.
    public mutating func edited(_ dimension: Dimension, _ text: String, item: String) {
        guard text != texts[dimension.rawValue] else { return }
        texts[dimension.rawValue] = text
        entries[dimension.rawValue].edited(text, item: item)
    }

    /// The texts typed in `dimensions`, all of them by default, with the item they were typed for, once; `nil` when
    /// nothing was typed. One typed back to what the field was filled with is not sent: it shows a rounded size, and
    /// the item's own stays exact.
    public mutating func take(_ dimensions: [Dimension] = Dimension.allCases) -> Submission? {
        var submission: Submission?
        for dimension in dimensions {
            let text = texts[dimension.rawValue]
            guard let taken = entries[dimension.rawValue].take(text), text != entries[dimension.rawValue].filled
            else { continue }
            var next = submission ?? Submission(itemID: taken.itemID)
            switch dimension {
            case .width: next.width = text
            case .depth: next.depth = text
            case .height: next.height = text
            }
            submission = next
        }
        return submission
    }
}
