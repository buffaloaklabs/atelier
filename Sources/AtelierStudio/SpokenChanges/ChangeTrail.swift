import Foundation

/// What a changed piece has shown, for Undo and "put the old one back" (decision 2108): the last kept one, then each
/// result since. `Result` is whatever puts a result back.
public struct ChangeTrail<Result: Sendable & Equatable>: Sendable, Equatable {
    /// The results since the last kept piece, oldest first.
    public private(set) var results: [Result] = []

    public init() {}

    /// What is shown now; nil when it is the last kept piece.
    public var shown: Result? { results.last }

    public var canUndo: Bool { !results.isEmpty }

    public mutating func show(_ result: Result) { results.append(result) }

    /// Changes what is shown without a step, as a turned model does.
    public mutating func replaceShown(_ result: Result) {
        guard !results.isEmpty else { return }
        results[results.count - 1] = result
    }

    /// Back one result; false when the last kept piece is shown already, so a second tap goes no further.
    public mutating func undo() -> Bool { results.popLast() != nil }

    /// Back to the last kept piece.
    public mutating func restore() -> Bool {
        defer { results = [] }
        return !results.isEmpty
    }

    /// What is shown is kept, and is what Undo goes back to from now on.
    public mutating func keep() -> Result? {
        defer { results = [] }
        return results.last
    }
}
