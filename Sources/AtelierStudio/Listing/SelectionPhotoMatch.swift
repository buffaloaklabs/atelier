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
    /// ("Left-hand chaise: mirrored after generating").
    public var reason: String?

    public init(hand: Hand, photoHand: Handedness? = nil, legs: Bool? = nil, fabric: Bool? = nil, reason: String? = nil)
    {
        self.hand = hand
        self.photoHand = photoHand
        self.legs = legs
        self.fabric = fabric
        self.reason = reason
    }

    /// `text` (a photo's alt text, caption and file name) against `selection`. Fabric and leg words are matched as
    /// whole words, case and punctuation ignored.
    public static func match(text: String, selection: ProductSelection) -> SelectionPhotoMatch {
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
                    [photoHand.words, noun].compactMap { $0 }.joined(separator: " ") + ": mirrored after generating"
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
