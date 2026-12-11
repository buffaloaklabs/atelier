import AtelierCore
import Foundation

/// How a product photo, by what the page says of it, matches the selection (decision 543): its hand, its legs and its
/// fabric, and the words the photo picker shows under it.
public struct SelectionPhotoMatch: Sendable, Equatable {
    public enum Hand: Sendable, Equatable {
        /// The photo shows the selection's hand.
        case same
        /// The photo shows the other hand: a model generated from it is mirrored.
        case other
        /// The photo's words name no hand, or the selection has none.
        case unknown
    }

    public var hand: Hand
    /// The hand the photo's words name, when they name one.
    public var photoHand: Handedness?
    /// Whether the photo shows the selection's legs; `nil` when the selection or the photo's words name none.
    public var legs: Bool?
    /// Whether the photo shows the selection's fabric; `nil` when the selection names none or the photo's words do
    /// not describe a variant.
    public var fabric: Bool?
    /// What matched, in words, hand first ("Right-hand chaise, walnut legs"), or the other hand's
    /// ("Left-hand chaise: to be mirrored").
    public var reason: String?
    /// Whether the photo's alt text or caption names another product, so it shows that one (decision 565).
    public var namesOtherProduct: Bool
    /// Whether the photo shows a feature or detail (its frame, foam, cover) rather than the product, by its file
    /// name, its alt text and caption naming no product (decision 567).
    public var showsDetail: Bool

    public init(
        hand: Hand, photoHand: Handedness? = nil, legs: Bool? = nil, fabric: Bool? = nil, reason: String? = nil,
        namesOtherProduct: Bool = false, showsDetail: Bool = false
    ) {
        self.namesOtherProduct = namesOtherProduct
        self.showsDetail = showsDetail
        self.hand = hand
        self.photoHand = photoHand
        self.legs = legs
        self.fabric = fabric
        self.reason = reason
    }

    /// `text` (a photo's alt text, caption and file name) against `selection`. Fabric and leg words are matched as
    /// whole words, case and punctuation ignored.
    /// A photo whose alt text or caption names a product other than `productName` matches nothing: its file name's
    /// words never set a hand, legs or fabric (decision 565).
    public static func match(text: String, selection: ProductSelection, productName: String? = nil)
        -> SelectionPhotoMatch
    {
        if PhotoText.namesOtherProduct(PhotoText.described(text), productName: productName, selection: selection) {
            return SelectionPhotoMatch(hand: .unknown, namesOtherProduct: true)
        }
        if PhotoText.showsDetail(text, productName: productName) {
            return SelectionPhotoMatch(hand: .unknown, showsDetail: true)
        }
        let words = " " + ListingParser.words(text) + " "
        func names(_ value: String) -> Bool {
            let wanted = ListingParser.words(value)
            return !wanted.isEmpty && words.contains(" \(wanted) ")
        }
        let photoHand = Handedness.read(text)
        let hand: Hand =
            switch (selection.handedness, photoHand) {
            case (let wanted?, let shown?): wanted == shown ? .same : .other
            default: .unknown
            }

        var legs: Bool?
        if let wanted = selection.legs?.value {
            if names(wanted) {
                legs = true
            } else if let shown = BuiltInFinish.match(text), !shown.isPlainColor {
                legs = BuiltInFinish.match(wanted) == shown
            }
        }

        var fabric: Bool?
        if let wanted = selection.fabric?.value {
            if names(wanted) {
                fabric = true
            } else if photoHand != nil || legs != nil {
                // The photo's words describe a variant, so they name its fabric; it is not this one.
                fabric = false
            }
        }

        let noun = configurationNoun(selection)
        var parts: [String] = []
        var reason: String?
        switch hand {
        case .same:
            if let photoHand { parts.append([photoHand.words, noun].compactMap { $0 }.joined(separator: " ")) }
        case .other:
            if let photoHand {
                reason =
                    [photoHand.words, noun].compactMap { $0 }.joined(separator: " ") + ": to be mirrored"
            }
        case .unknown:
            break
        }
        if reason == nil {
            if legs == true, let value = selection.legs?.value { parts.append("\(value.lowercased()) legs") }
            if fabric == true, let value = selection.fabric?.value { parts.append(value) }
            reason = parts.isEmpty ? nil : parts.joined(separator: ", ")
        }
        return SelectionPhotoMatch(hand: hand, photoHand: photoHand, legs: legs, fabric: fabric, reason: reason)
    }

    /// "chaise" or "arm" when the selection's configuration names one; `nil` otherwise.
    static func configurationNoun(_ selection: ProductSelection) -> String? {
        let text = ListingParser.words(
            selection.options.filter { $0.role == .configuration }.map(\.value).joined(separator: " "))
        if (" " + text + " ").contains(" chaise ") { return "chaise" }
        if (" " + text + " ").contains(" arm ") { return "arm" }
        return nil
    }
}
