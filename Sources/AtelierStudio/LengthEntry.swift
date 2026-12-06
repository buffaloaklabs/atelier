import AtelierCore
import Foundation

/// A length typed in feet and inches over a value held in meters (decision 367). The field shows the value rounded to
/// the half inch; until the person edits that text, `value` is the exact meters it started from, so showing a value and
/// saving it untouched never changes it, and an unconfirmed value stays exactly what it was.
public struct LengthEntry: Sendable, Equatable {
    public let original: Double
    public var text: String

    public init(_ meters: Double) {
        original = meters
        text = Length.feetAndInches(meters)
    }

    /// Whether the text differs from the shown form of `original`.
    public var isEdited: Bool {
        text.trimmingCharacters(in: .whitespaces) != Length.feetAndInches(original)
    }

    /// The exact `original` while the text is untouched; else the text read by `Length.parse`, or `nil` when it is
    /// not a finite length.
    public var value: Double? {
        guard isEdited else { return original }
        return Length.parse(text).flatMap { $0.isFinite ? $0 : nil }
    }
}
