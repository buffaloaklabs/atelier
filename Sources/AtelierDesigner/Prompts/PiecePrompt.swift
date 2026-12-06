import AtelierCore
import Foundation

/// The prompt of the piece extraction (decision 309): a pasted product description, read into a piece's fields. The
/// model fills only what the description states and copies each dimension's text exactly, so Core can read every
/// number again from the description itself.
public enum PiecePrompt {
    /// The instructions: what to fill, the kinds, and the rule that every dimension is quoted exactly.
    public static var instructions: String {
        let kinds = FurnitureKind.allCases.map(\.rawValue).joined(separator: ", ")
        return """
            You read a furniture product's description, pasted by a person who is choosing pieces for their house, \
            and fill in the product's fields.

            - Fill only what the description states. Leave out any field it does not state; never estimate or \
            convert a number.
            - For each dimension (width side to side, depth front to back, height floor to top), copy the \
            dimension's text exactly as the description writes it into quote, character for character, such as \
            64"W or 163 cm. Give the number in the quote as value and its unit as unit (in, ft, cm, mm or m).
            - Give the overall dimensions, not a seat's or an arm's.
            - Give kind as one of: \(kinds). Use other when none fits.
            - Give productURL only when the description holds a web address for the product.
            - Write the name, maker and notes as the description gives them; write any notes of your own in \
            American English. Put no measurement or other number in notes: every number is read again from the \
            description, and notes are not.
            """
    }

    /// The request: the description, whole, after a line saying what it is.
    public static func request(description: String) -> String {
        "The product description:\n\n\(description)"
    }
}
