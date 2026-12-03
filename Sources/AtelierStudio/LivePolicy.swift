import AtelierCore
import Foundation

/// What a drag checks while it moves (decision 250).
public struct LivePolicy: Sendable, Equatable {
    /// Whether a drag runs soft rules at all; when `false` the soft score waits for the release.
    public var softWhileDragging: Bool
    /// `.full` or `.scores`: the soft pass during a drag.
    public var softMode: EvaluationMode

    /// `softMode` must run the soft rules: `.full` or `.scores`.
    public init(softWhileDragging: Bool, softMode: EvaluationMode) {
        precondition(softMode.runsSoftRules, "A live soft pass runs .full or .scores, not \(softMode)")
        self.softWhileDragging = softWhileDragging
        self.softMode = softMode
    }

    /// Decision 250: a drag frame with a soft pass and the plan scene took 26 to 27 ms in `living-dining-open` and over
    /// 16 ms in `living-narrow`, so a drag checks `.hardOnly` alone and the soft score is computed in full when it ends.
    public static let standard = LivePolicy(softWhileDragging: false, softMode: .full)
}
