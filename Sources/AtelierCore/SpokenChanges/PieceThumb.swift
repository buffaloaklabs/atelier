import Foundation

/// A thumb up or down given to a piece in the headset (decision 2121): an opinion for the Mac to keep, which changes no
/// layout.
public struct PieceThumb: Codable, Sendable, Equatable {
    /// The piece pinched and its like, which are one product.
    public var itemIDs: [String]
    /// Nil takes the thumb back.
    public var isUp: Bool?

    public init(itemIDs: [String], isUp: Bool?) {
        self.itemIDs = itemIDs
        self.isUp = isUp
    }
}

/// Which items may be given a thumb, and those that have one, from the Mac (decision 2121). It replaces what the headset
/// knew.
public struct PieceThumbs: Codable, Sendable, Equatable {
    public static let maximumItems = 1000

    /// The items that stand for a real piece.
    public var offered: [String]
    public var up: [String]
    public var down: [String]

    public init(offered: [String] = [], up: [String] = [], down: [String] = []) {
        self.offered = offered
        self.up = up
        self.down = down
    }

    public func isUp(_ itemID: String) -> Bool? {
        up.contains(itemID) ? true : down.contains(itemID) ? false : nil
    }

    /// As it is once `thumb` is given.
    public func giving(_ thumb: PieceThumb) -> PieceThumbs {
        var next = self
        next.up.removeAll(where: thumb.itemIDs.contains)
        next.down.removeAll(where: thumb.itemIDs.contains)
        switch thumb.isUp {
        case true?: next.up += thumb.itemIDs
        case false?: next.down += thumb.itemIDs
        case nil: break
        }
        return next
    }
}
