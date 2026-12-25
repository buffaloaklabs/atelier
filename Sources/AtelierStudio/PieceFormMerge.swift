import AtelierCore
import Foundation

/// A piece's form saved over a piece that changed since the form was filled from it, on another Mac say (decision
/// 1564): only the fields the form changed are written, and a field changed on both sides is found, to be asked about.
extension PieceForm {
    /// The parts of a piece the form edits, each written on its own.
    public enum Part: String, Sendable, CaseIterable {
        case name, maker, kind, width, depth, height, price, status, productURL, notes

        /// "price", "web address", … as a sentence names it.
        public var words: String {
            switch self {
            case .productURL: "web address"
            default: rawValue
            }
        }
    }

    /// The parts this form and `stored` both changed from `opened`, the piece the form was filled from, to different
    /// values.
    public func conflicts(from opened: Piece, with stored: Piece) -> [Part] {
        Part.allCases.filter {
            !shows($0, of: opened) && PieceForm.differs($0, opened, stored) && !shows($0, of: stored)
        }
    }

    /// Takes from `stored` each part it changed from `opened` and this form did not.
    public mutating func takeChanges(from opened: Piece, to stored: Piece) {
        let taken = PieceForm(piece: stored, unit: unit)
        for part in Part.allCases where shows(part, of: opened) && PieceForm.differs(part, opened, stored) {
            switch part {
            case .name: name = taken.name
            case .maker: maker = taken.maker
            case .kind: kind = taken.kind
            case .width: width = taken.width
            case .depth: depth = taken.depth
            case .height:
                height = taken.height
                heightUnconfirmed = taken.heightUnconfirmed
            case .price: price = taken.price
            case .status: status = taken.status
            case .productURL: productURL = taken.productURL
            case .notes: notes = taken.notes
            }
        }
    }

    /// `stored` with the parts this form changed from it, their values from `draft`, this form validated. A part the form
    /// shows as it is stored is left exactly as stored, so a length is not rounded to the form's tenths.
    public func applied(_ draft: PieceDraft, to stored: Piece) -> Piece {
        var piece = stored
        for part in Part.allCases where !shows(part, of: stored) {
            switch part {
            case .name: piece.name = draft.name
            case .maker: piece.maker = draft.maker
            case .kind: piece.kind = draft.kind
            case .width: piece.size.width = draft.size.width
            case .depth: piece.size.depth = draft.size.depth
            case .height:
                if !showsLength(.height, stored.size.height) { piece.size.height = draft.size.height }
                piece.heightUnconfirmed = heightUnconfirmed ? true : nil
            case .price: piece.price = draft.price
            case .status: piece.status = draft.status
            case .productURL: piece.productURL = draft.productURL
            case .notes: piece.notes = draft.notes
            }
        }
        return piece
    }

    /// Whether `part` reads as it would in a form filled from `piece`.
    private func shows(_ part: Part, of piece: Piece) -> Bool {
        func same(_ text: String, _ stored: String?) -> Bool {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
                == (stored ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return switch part {
        case .name: same(name, piece.name)
        case .maker: same(maker, piece.maker)
        case .kind: kind == piece.kind
        case .width: showsLength(.width, piece.size.width)
        case .depth: showsLength(.depth, piece.size.depth)
        case .height:
            showsLength(.height, piece.size.height) && heightUnconfirmed == (piece.heightUnconfirmed == true)
        case .price:
            same(price, piece.price?.words)
                || (piece.price != nil && ProductPrice.read(price, defaultCurrency: "USD") == piece.price)
        case .status: status == piece.status
        case .productURL: same(productURL, piece.productURL)
        case .notes: same(notes, piece.notes)
        }
    }

    /// Whether the length field `field` reads as `stored` meters would, in the form's unit from the start or through the
    /// other unit, whose tenths `setUnit` rounded to.
    private func showsLength(_ field: Field, _ stored: Double) -> Bool {
        let text = text(field).trimmingCharacters(in: .whitespacesAndNewlines)
        if text == PieceForm.format(stored, in: unit) { return true }
        var other = PieceForm(unit: unit == .inches ? .centimeters : .inches)
        other.set(field, to: PieceForm.format(stored, in: other.unit))
        other.setUnit(unit)
        return text == other.text(field)
    }

    /// Whether `part` differs between two pieces.
    private static func differs(_ part: Part, _ a: Piece, _ b: Piece) -> Bool {
        switch part {
        case .name: a.name != b.name
        case .maker: a.maker != b.maker
        case .kind: a.kind != b.kind
        case .width: a.size.width != b.size.width
        case .depth: a.size.depth != b.size.depth
        case .height:
            a.size.height != b.size.height || (a.heightUnconfirmed == true) != (b.heightUnconfirmed == true)
        case .price: a.price != b.price
        case .status: a.status != b.status
        case .productURL: a.productURL != b.productURL
        case .notes: a.notes != b.notes
        }
    }
}
