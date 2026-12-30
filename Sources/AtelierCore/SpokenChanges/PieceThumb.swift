import Foundation

/// A thumb up or down given to a piece in the headset (decision 2121): an opinion for the Mac to keep, which changes no
/// layout. It names the piece the owner sees and not the item, which may stand for another by the time this arrives.
public struct PieceThumb: Codable, Sendable, Equatable {
    public var pieceID: String
    /// Nil takes the thumb back.
    public var isUp: Bool?

    public init(pieceID: String, isUp: Bool?) {
        self.pieceID = pieceID
        self.isUp = isUp
    }
}

/// Which pieces may be given a thumb, and those that have one, from the Mac (decision 2121). It replaces what the headset
/// knew.
public struct PieceThumbs: Codable, Sendable, Equatable {
    public static let maximumPieces = 1000

    public var offered: [String]
    public var up: [String]
    public var down: [String]

    public init(offered: [String] = [], up: [String] = [], down: [String] = []) {
        self.offered = offered
        self.up = up
        self.down = down
    }

    public func isUp(_ pieceID: String) -> Bool? {
        up.contains(pieceID) ? true : down.contains(pieceID) ? false : nil
    }

    /// As it is once `thumb` is given.
    public func giving(_ thumb: PieceThumb) -> PieceThumbs {
        var next = self
        next.up.removeAll { $0 == thumb.pieceID }
        next.down.removeAll { $0 == thumb.pieceID }
        switch thumb.isUp {
        case true?: next.up.append(thumb.pieceID)
        case false?: next.down.append(thumb.pieceID)
        case nil: break
        }
        return next
    }
}
