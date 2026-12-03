import Foundation

/// A key's presses read from samples of whether it is down, for a key the app cannot receive as an event (decision
/// 267): during a drag on the canvas AppKit tracks the mouse in a loop of its own and key events never reach the app,
/// so the canvas reads Escape's state on a timer instead.
///
/// A press counts once, when a sample finds the key down after one found it up; a key already down when watching
/// begins counts only after it is released and pressed again.
public struct KeyPressEdge: Sendable, Equatable {
    public private(set) var isDown: Bool

    /// Starts watching a key that is down, or not, now.
    public init(isDown: Bool) {
        self.isDown = isDown
    }

    /// The key's state now. Returns whether this sample is a new press.
    public mutating func sample(isDown down: Bool) -> Bool {
        defer { isDown = down }
        return down && !isDown
    }
}
