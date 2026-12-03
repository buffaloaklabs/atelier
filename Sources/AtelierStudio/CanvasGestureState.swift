import Foundation

/// The canvas's drag gesture as the studio reads it, apart from SwiftUI so it can be tested (decision 266).
///
/// A gesture begins on its first move and moves after that. Escape cancels it: every later move and its end are
/// ignored, so a pointer still moving after Escape cannot grab the item again, and its release commits nothing. A
/// gesture is told by `GestureID` (the canvas uses where it began): a move of another gesture begins afresh, so a
/// gesture whose end never arrived cannot swallow the next.
public struct CanvasGestureState<GestureID: Equatable & Sendable>: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case idle
        case dragging(GestureID)
        case canceled(GestureID)
    }

    /// What a move does.
    public enum Action: Sendable, Equatable {
        /// The gesture's first move: grab what is under its start, then move.
        case begin
        case move
        /// A move of a canceled gesture.
        case ignore
    }

    public private(set) var phase: Phase = .idle

    public init() {}

    /// The pointer moved in `gesture`.
    public mutating func changed(_ gesture: GestureID) -> Action {
        switch phase {
        case .dragging(let current) where current == gesture:
            return .move
        case .canceled(let current) where current == gesture:
            return .ignore
        default:
            phase = .dragging(gesture)
            return .begin
        }
    }

    /// Escape: cancels the gesture under way. Returns whether there was one.
    public mutating func cancel() -> Bool {
        guard case .dragging(let gesture) = phase else { return false }
        phase = .canceled(gesture)
        return true
    }

    /// The pointer was released. Returns whether the drag ends with its move, which it does unless the gesture was
    /// canceled; either way the next move begins a new gesture.
    public mutating func ended() -> Bool {
        defer { phase = .idle }
        if case .dragging = phase { return true }
        return false
    }
}
